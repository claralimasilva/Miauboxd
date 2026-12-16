import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_mention_text.dart';

void main() {
  test('recognizes full handle tokens, not email or overlong usernames', () {
    final matches = socialMentions(
      'Oi @Maria_1, @abc! foo@bar.com @ab @abcdefghijklmnopqrstuvwxyz',
    ).map((m) => m.group(1)).toList();
    expect(matches, ['Maria_1', 'abc']);
  });
}
