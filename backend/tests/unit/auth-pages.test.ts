import './setup-env.js';
import { describe, expect, it } from 'vitest';
import { emailConfirmedPage, resetPasswordPage } from '../../src/pages/auth-pages.js';

function render(fn: (req: any, res: any) => void) {
  const headers: Record<string, string> = {};
  let body = '';
  const res: any = { setHeader: (k: string, v: string) => (headers[k] = v), type: () => res, send: (b: string) => (body = b) };
  fn({}, res);
  return { headers, body };
}

describe('email link pages', () => {
  it('only run their own script, never framed or cached', () => {
    for (const fn of [emailConfirmedPage, resetPasswordPage]) {
      const { headers, body } = render(fn);
      const nonce = /'nonce-([^']+)'/.exec(headers['Content-Security-Policy'])![1];
      expect(headers['Content-Security-Policy']).toContain("frame-ancestors 'none'");
      expect(headers['Content-Security-Policy']).toContain("connect-src 'self'");
      expect(headers['Cache-Control']).toBe('no-store');
      expect(body).toContain(`<script nonce="${nonce}">`);
    }
  });
  it('the reset page posts the new password with the link token', () => {
    const { body } = render(resetPasswordPage);
    expect(body).toContain("fetch('/v1/auth/password'");
    expect(body).toContain('Repeat new password');
  });
});
