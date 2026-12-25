/** Which provider errors are worth another try. */
import OpenAI from 'openai';
import { describe, expect, it } from 'vitest';
import { mapError } from '../../src/services/ai/openai.js';

const e429 = (body: Record<string, string>) => OpenAI.APIError.generate(429, { error: body }, undefined, new Headers());

describe('mapError', () => {
  it('does not retry when the account is out of credit or over its spend limit', () => {
    for (const code of ['project_spend_limit_exceeded', 'insufficient_quota']) {
      const e = mapError(e429({ code, type: 'insufficient_quota', message: 'limit' }));
      expect(e.retryable).toBe(false);
      expect(e.code).toBe('provider_error');
    }
  });

  it('still retries a real rate limit', () => {
    const e = mapError(e429({ code: 'rate_limit_exceeded', type: 'requests', message: 'slow down' }));
    expect(e).toMatchObject({ code: 'rate_limited', retryable: true });
  });
});
