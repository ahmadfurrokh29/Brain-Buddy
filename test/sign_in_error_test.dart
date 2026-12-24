import 'package:brain_buddy/core/squads.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';

void main() {
  test('a cancelled Google sign-in says so', () {
    expect(signInErrorMessage(const GoogleSignInException(code: GoogleSignInExceptionCode.canceled)), 'Sign-in cancelled.');
  });

  test('other Google problems show their reason', () {
    final text = signInErrorMessage(const GoogleSignInException(code: GoogleSignInExceptionCode.unknownError));
    expect(text, contains('(Google: unknownError)'));
  });

  test('a refused Google token points at the phone clock', () {
    final text = signInErrorMessage(FirebaseAuthException(code: 'invalid-credential'));
    expect(text, contains('date and time'));
    expect(text, contains('(invalid-credential)'));
  });

  test('no internet stays plain', () {
    expect(signInErrorMessage(FirebaseAuthException(code: 'network-request-failed')),
        'No internet connection. Please try again.');
  });
}
