import 'package:flutter_test/flutter_test.dart';
import 'package:warrantra/core/utils/password.dart';

void main() {
  test('accepts a reasonable password', () {
    expect(passwordProblems('river-lamp-42'), isEmpty);
    expect(PasswordRules('river-lamp-42').all, isTrue);
  });
  test('names each problem, like the server', () {
    expect(passwordProblems('short1'), contains('Use at least 10 characters'));
    expect(passwordProblems('onlyletterslong'), contains('Include a number'));
    expect(passwordProblems('1234567890123'), contains('Include a letter'));
    expect(passwordProblems(' river-lamp-42'), contains("Don't start or end with a space"));
    expect(passwordProblems('Password123'), contains('This password is too common'));
    expect(passwordProblems('aaaaaaaaaaaa'), contains("Don't repeat one character"));
    expect(passwordProblems('sam.lee2024x', email: 'sam.lee@example.com'), contains("Don't use your email in the password"));
  });
}
