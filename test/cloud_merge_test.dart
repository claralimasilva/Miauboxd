import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('three way merge preserves deletion and independent changes', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    MediaEntry e(String id, double rating) =>
        MediaEntry(id: id, title: id, kind: MediaKind.film, rating: rating);
    final base = cloudPayload([e('a', 1), e('b', 1)], prefs);
    final local = cloudPayload([e('b', 1)], prefs);
    final remote = cloudPayload([e('a', 1), e('b', 5)], prefs);
    final plan = CloudMergePlan(local, remote, base: base);
    expect(plan.conflicts, isEmpty);
    final result = validateCloudPayload(
      plan.resolve({}, remotePreferences: false),
    );
    expect(result.single.id, 'b');
    expect(result.single.rating, 5);
  });
  test('merge keeps distinct works and chooses conflicting version', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    MediaEntry entry(String id, double rating) =>
        MediaEntry(id: id, title: id, kind: MediaKind.film, rating: rating);
    final local = cloudPayload([entry('a', 1), entry('b', 2)], prefs);
    final remote = cloudPayload([entry('a', 5), entry('c', 3)], prefs);
    final plan = CloudMergePlan(local, remote);
    expect(plan.conflicts, ['a']);
    final result = validateCloudPayload(
      plan.resolve({'a'}, remotePreferences: false),
    );
    expect(result.length, 3);
    expect(result.firstWhere((e) => e.id == 'a').rating, 5);
  });
}
