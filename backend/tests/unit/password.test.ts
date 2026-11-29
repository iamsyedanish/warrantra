import './setup-env.js';
import { describe, expect, it } from 'vitest';
import { passwordProblems } from '../../src/lib/password.js';
import * as V from '../../src/validators/index.js';

describe('password policy', () => {
  it('accepts a reasonable password', () => {
    expect(passwordProblems('river-lamp-42')).toEqual([]);
  });
  it('names each problem', () => {
    expect(passwordProblems('short1')).toContain('Use at least 10 characters');
    expect(passwordProblems('onlyletterslong')).toContain('Include a number');
    expect(passwordProblems('1234567890123')).toContain('Include a letter');
    expect(passwordProblems(' river-lamp-42')).toContain("Don't start or end with a space");
    expect(passwordProblems('Password123')).toContain('This password is too common');
    expect(passwordProblems('aaaaaaaaaaaa')).toContain("Don't repeat one character");
  });
  it('rejects passwords containing the email name', () => {
    expect(passwordProblems('sam.lee2024x', 'sam.lee@example.com')).toContain("Don't use your email in the password");
    expect(passwordProblems('sam.lee2024x', 'jo@example.com')).toEqual([]);
  });
  it('is enforced by the sign-up and password-change validators', () => {
    expect(V.SignUpBody.safeParse({ email: 'jo@example.com', password: 'password123' }).success).toBe(false);
    expect(V.SignUpBody.safeParse({ email: 'jo@example.com', password: 'river-lamp-42' }).success).toBe(true);
    expect(V.PasswordUpdateBody.safeParse({ password: 'abc' }).success).toBe(false);
    expect(V.PasswordUpdateBody.safeParse({ password: 'river-lamp-42' }).success).toBe(true);
  });
});
