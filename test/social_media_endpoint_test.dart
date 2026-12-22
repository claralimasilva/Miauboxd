import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_media_endpoint.dart';

void main() {
  test('only a valid dedicated HTTPS origin can carry attachment requests', () {
    expect(
      socialMediaEndpointFromOrigin('https://media.example.com/').toString(),
      'https://media.example.com/functions/v1/miauboxd-social-media',
    );
    for (final value in [
      '',
      'http://media.example.com',
      'https://media.example.com/elsewhere',
      'https://media.example.com:8443',
      'https://media.example.com/?q=1',
      'https://media.example.com/#other',
      'https://media.example.com@elsewhere.example.com',
      'https://@media.example.com',
      'https://media.example.com\\@elsewhere.example.com',
      'https://127.0.0.1',
      'https://localhost',
      ' https://media.example.com',
    ]) {
      expect(socialMediaEndpointFromOrigin(value), isNull, reason: value);
    }
  });
}
