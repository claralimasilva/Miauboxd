import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/miau_oauth_browser.dart';

void main() {
  final redirect = Uri.parse('https://app.example.test/auth/callback');
  test('matches only the configured HTTPS callback', () {
    expect(
      MiauOAuthBrowser.isCallback(
        redirect.replace(queryParameters: {'state': 's', 'code': 'c'}),
        redirect,
      ),
      isTrue,
    );
    expect(
      MiauOAuthBrowser.isCallback(
        redirect.replace(
          queryParameters: {'state': 's', 'error': 'access_denied'},
        ),
        redirect,
      ),
      isTrue,
    );
    for (final url in [
      'https://other.example.test/auth/callback?state=s&code=c',
      'https://app.example.test/other?state=s&code=c',
      'https://app.example.test/auth/callback?state=s&state=t&code=c',
      'https://app.example.test/auth/callback?code=c',
      'https://app.example.test/auth/callback?state=s&code=c#fragment',
      'http://app.example.test/auth/callback?state=s&code=c',
      'https://app.example.test/auth/callback?state=s&code=c&error=denied',
      'https://app.example.test/auth/callback?state=s&error=one&error=two',
    ]) {
      expect(MiauOAuthBrowser.isCallback(Uri.parse(url), redirect), isFalse);
    }
  });
  test('native builds never open browser adapter or consume web callbacks', () {
    expect(MiauOAuthBrowser.available, isFalse);
    expect(MiauOAuthBrowser.capture(redirect), isFalse);
    expect(MiauOAuthBrowser.consume(redirect), isNull);
  });
}
