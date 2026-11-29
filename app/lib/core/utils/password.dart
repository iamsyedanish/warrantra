/// Password policy, the same as the server's (backend/src/lib/password.ts).
/// Keep the two in step.
library;

const passwordMin = 10;
const passwordMax = 128;

const _common = {
  'password', 'password1', 'password12', 'password123', 'password1234', 'passw0rd', '1234567890', '12345678910',
  'qwertyuiop', 'qwerty1234', 'qwerty123456', 'iloveyou12', 'abc1234567', 'abcd123456', 'welcome123', 'letmein123',
  'warrantra', 'warrantra1', 'warrantra12', 'warrantra123', 'admin12345', 'football12', 'baseball12', '1q2w3e4r5t',
};

/// The three rules shown as a live checklist while typing.
class PasswordRules {
  PasswordRules(String pw)
      : length = pw.length >= passwordMin && pw.length <= passwordMax,
        letter = RegExp('[A-Za-z]').hasMatch(pw),
        digit = RegExp(r'\d').hasMatch(pw);
  final bool length;
  final bool letter;
  final bool digit;
  bool get all => length && letter && digit;
}

/// Plain-language problems with a password; empty when it's acceptable.
List<String> passwordProblems(String pw, {String? email}) {
  final out = <String>[];
  final r = PasswordRules(pw);
  if (pw.length < passwordMin) out.add('Use at least $passwordMin characters');
  if (pw.length > passwordMax) out.add('Use at most $passwordMax characters');
  if (!r.letter) out.add('Include a letter');
  if (!r.digit) out.add('Include a number');
  if (pw != pw.trim()) out.add("Don't start or end with a space");
  if (RegExp(r'^(.)\1+$').hasMatch(pw)) out.add("Don't repeat one character");
  if (_common.contains(pw.toLowerCase())) out.add('This password is too common');
  final local = (email ?? '').trim().split('@').first.toLowerCase();
  if (local.length >= 4 && pw.toLowerCase().contains(local)) out.add("Don't use your email in the password");
  return out;
}
