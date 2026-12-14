import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('cloud payload excludes credentials and validates library', () async {
    SharedPreferences.setMockInitialValues({
      'steam_api_key': 'secret',
      'miau_goals_v1': '[]',
      'library_pinned_ids': ['a'],
    });
    final prefs = await SharedPreferences.getInstance();
    final payload = cloudPayload([
      MediaEntry(id: 'a', title: 'A', kind: MediaKind.film),
    ], prefs);
    expect(payload.toString(), isNot(contains('secret')));
    expect(validateCloudPayload(payload).single.id, 'a');
  });
}
