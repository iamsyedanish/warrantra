/**
 * Password policy shared by sign-up, password change and the reset page.
 * Mirrors app/lib/core/utils/password.dart; keep the two in step.
 */
const COMMON = new Set([
  'password', 'password1', 'password12', 'password123', 'password1234', 'passw0rd', '1234567890', '12345678910',
  'qwertyuiop', 'qwerty1234', 'qwerty123456', 'iloveyou12', 'abc1234567', 'abcd123456', 'welcome123', 'letmein123',
  'warrantra', 'warrantra1', 'warrantra12', 'warrantra123', 'admin12345', 'football12', 'baseball12', '1q2w3e4r5t',
]);

export const PASSWORD_MIN = 10;
export const PASSWORD_MAX = 128;

/** Plain-language problems with a password; empty when it's acceptable. */
export function passwordProblems(pw: string, email?: string | null): string[] {
  const out: string[] = [];
  if (pw.length < PASSWORD_MIN) out.push(`Use at least ${PASSWORD_MIN} characters`);
  if (pw.length > PASSWORD_MAX) out.push(`Use at most ${PASSWORD_MAX} characters`);
  if (!/[A-Za-z]/.test(pw)) out.push('Include a letter');
  if (!/\d/.test(pw)) out.push('Include a number');
  if (pw !== pw.trim()) out.push("Don't start or end with a space");
  if (/^(.)\1+$/.test(pw)) out.push("Don't repeat one character");
  if (COMMON.has(pw.toLowerCase())) out.push('This password is too common');
  const local = (email ?? '').split('@')[0]?.toLowerCase() ?? '';
  if (local.length >= 4 && pw.toLowerCase().includes(local)) out.push("Don't use your email in the password");
  return out;
}
