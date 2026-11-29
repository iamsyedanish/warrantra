/**
 * Replay-safe adds. Changes made offline are sent again if a connection drops
 * after the server saved them but before the phone heard back. When such a
 * request carries an Idempotency-Key, the first successful answer is kept for
 * a week and a repeat with the same key gets that answer back instead of
 * creating a second copy. Requests without the header are untouched.
 */
import type { NextFunction, Request, Response } from 'express';
import { conflict } from '../lib/errors.js';
import { logger } from '../lib/logger.js';
import { serviceClient } from '../lib/supabase.js';
import { authOf } from './auth.js';

type Row = Record<string, unknown>;

export function replaySafe() {
  return async (req: Request, res: Response, next: NextFunction) => {
    const key = req.header('Idempotency-Key');
    if (!key || !/^[A-Za-z0-9_-]{8,128}$/.test(key)) return next();
    try {
      const userId = authOf(req).userId;
      const path = req.baseUrl + req.path;
      const svc = serviceClient();
      const { data: seen } = await svc.from('idempotency_keys').select('method, path, status, response').eq('user_id', userId).eq('key', key).maybeSingle();
      const prior = seen as Row | null;
      if (prior) {
        if (prior.method !== req.method || prior.path !== path) {
          return next(conflict('idempotency_key_reused', 'This change was already sent for something else.'));
        }
        res.setHeader('Idempotent-Replay', 'true');
        return res.status(Number(prior.status)).json(prior.response);
      }
      const json = res.json.bind(res);
      res.json = (body: unknown) => {
        if (res.statusCode >= 200 && res.statusCode < 300) {
          void svc.from('idempotency_keys')
            .insert({ user_id: userId, key, method: req.method, path, status: res.statusCode, response: body as Row })
            .then(({ error }) => error && logger.warn({ err: error.message }, 'idempotency key not stored'));
        }
        return json(body);
      };
      return next();
    } catch (err) {
      return next(err);
    }
  };
}
