import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/price_alerts.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('price target accepts BRL cents without floating point rounding', () {
    expect(parsePriceTarget('19,90'), 1990);
    expect(parsePriceTarget('19.9'), 1990);
    expect(parsePriceTarget(' 0 '), 0);
    expect(parsePriceTarget('9999999,99'), 999999999);
    for (final invalid in [
      '',
      '-1',
      'NaN',
      '1e3',
      '1,234',
      '10000000',
      '1.000,00',
    ]) {
      expect(parsePriceTarget(invalid), isNull);
    }
  });

  test('notice preserves exact Steam identity, date and read state', () {
    final row = PriceNotice.fromJson({
      'id': 'notice',
      'app_id': 1145360,
      'price_cents': 1990,
      'regular_cents': 3980,
      'discount': 50,
      'created_at': '2026-12-17T22:00:00Z',
      'expires_at': '2026-12-24T22:00:00Z',
      'seen': true,
    });
    expect(row.appId, 1145360);
    expect(row.current, 1990);
    expect(row.regular, 3980);
    expect(row.discount, 50);
    expect(row.expiry, DateTime.utc(2026, 12, 24, 22));
    expect(row.seen, isTrue);
  });

  test(
    'wishlist reconciliation keeps a Steam ID while another planned copy remains',
    () {
      MediaEntry game(String id, MediaStatus status, {int steamId = 1145360}) =>
          MediaEntry(
            id: id,
            title: 'Hades',
            kind: MediaKind.game,
            status: status,
            steamAppId: steamId,
          );
      final before = plannedSteamIds([
        game('one', MediaStatus.planned),
        game('two', MediaStatus.planned),
        game('software', MediaStatus.notGame, steamId: 2),
      ]);
      expect(before, {1145360});
      final after = plannedSteamIds([
        game('one', MediaStatus.active),
        game('two', MediaStatus.planned),
      ]);
      expect(before.difference(after), isEmpty);
      expect(
        before.difference(
          plannedSteamIds([game('one', MediaStatus.completed)]),
        ),
        {1145360},
      );
    },
  );
}
