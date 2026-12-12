import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/app_updater.dart';

void main() {
  test('version comparison is numeric', () {
    expect(compareVersions('1.0.10', '1.0.9'), greaterThan(0));
    expect(compareVersions('v1.0.2', '1.0.2'), 0);
  });
  test('release must contain exact APK and checksum assets', () {
    final data = <String, dynamic>{'tag_name': 'v1.0.20', 'assets': []};
    expect(() => ReleaseUpdate.parse(data, '1.0.19'), throwsFormatException);
    expect(ReleaseUpdate.parse(data, '1.0.20'), isNull);
    data['assets'] = [
      for (final name in ['miauboxd.apk', 'miauboxd.apk.sha256'])
        {
          'name': name,
          'browser_download_url':
              'https://github.com/claralimasilva/Miauboxd/releases/download/v1.0.20/$name',
        },
    ];
    expect(ReleaseUpdate.parse(data, '1.0.19')?.version, '1.0.20');
  });
}
