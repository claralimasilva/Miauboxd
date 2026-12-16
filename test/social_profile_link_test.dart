import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_profile_link.dart';

void main() {
  test('invitation contains a public handle and HTTPS profile URL', () {
    final url = profileShareUrl(' @Clara_01 ');
    expect(url.scheme, 'https');
    expect(url.host, 'claralimasilva.github.io');
    expect(url.path, '/Miauboxd/perfil/');
    expect(url.queryParameters, {'u': 'clara_01'});
    expect(
      profileInvitation('Clara_01'),
      'Me adicione no Miauboxd @clara_01: https://claralimasilva.github.io/Miauboxd/perfil/?u=clara_01',
    );
  });

  test('rejects invalid handles and URL injection', () {
    for (final value in ['a', 'a/b', 'a?token=secret', 'https://example.org']) {
      expect(normalizeProfileHandle(value), isNull);
      expect(() => profileShareUrl(value), throwsArgumentError);
    }
  });
}
