import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/psn_auth.dart';

void main() {
  test(
    'refresh retains original token when provider omits replacement',
    () async {
      final client = MockClient((request) async {
        expect(request.url.host, PsnAuth.host);
        expect(request.bodyFields['grant_type'], 'refresh_token');
        expect(request.bodyFields['refresh_token'], 'old');
        return http.Response(
          jsonEncode({'access_token': 'new', 'expires_in': 3600}),
          200,
        );
      });
      final auth = await PsnAuth(client).refresh('old');
      expect(auth.accessToken, 'new');
      expect(auth.refreshToken, 'old');
      expect(auth.expired, isFalse);
      expect(PsnAuthorization.fromJson(auth.toJson()).refreshToken, 'old');
    },
  );

  test('NPSSO exchange checks redirect and does not follow it', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.host, PsnAuth.host);
      expect(request.followRedirects, isFalse);
      if (calls == 1) {
        expect(
          request.headers['cookie'] ?? request.headers['Cookie'],
          startsWith('npsso='),
        );
        return http.Response(
          '',
          302,
          headers: {'location': '${PsnAuth.redirect}/?code=abc'},
        );
      }
      expect(request.bodyFields['code'], 'abc');
      return http.Response(
        jsonEncode({
          'access_token': 'access',
          'refresh_token': 'refresh',
          'expires_in': 3600,
        }),
        200,
      );
    });
    final auth = await PsnAuth(
      client,
    ).exchangeNpsso(List.filled(64, 'a').join());
    expect(auth.refreshToken, 'refresh');
    expect(calls, 2);
  });
}
