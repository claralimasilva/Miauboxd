import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/artist_catalog.dart';
import 'package:miauboxd/artist_statistics.dart';
import 'package:miauboxd/library.dart';

const actor = ArtistCredit(
  id: 'tmdb:person:10',
  name: 'Alex',
  role: ArtistRole.actor,
);
const director = ArtistCredit(
  id: 'tmdb:person:10',
  name: 'Alex',
  role: ArtistRole.director,
);
const other = ArtistCredit(
  id: 'tmdb:person:11',
  name: 'Alex',
  role: ArtistRole.actor,
);
const voice = ArtistCredit(
  id: 'anilist:staff:10',
  name: 'Aoi',
  role: ArtistRole.voiceActor,
);

MediaEntry film(
  int id, {
  MediaStatus status = MediaStatus.completed,
  List<String> aliases = const [],
  List<ActivityRecord>? history,
}) => MediaEntry(
  id: 'tmdb:movie:$id',
  title: 'Film $id',
  kind: MediaKind.film,
  status: status,
  externalIds: aliases,
  history: history,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'counts distinct completed works, not repeat activities or roles',
    () async {
      final first = film(
        1,
        aliases: ['imdb:tt10'],
        history: [
          ActivityRecord(DateTime(2026, 12, 1), null, 'Filme assistido'),
          ActivityRecord(DateTime(2026, 12, 2), null, 'Filme reassistido'),
        ],
      );
      final duplicate = MediaEntry(
        id: 'imdb:tt10',
        title: 'Alternative',
        kind: MediaKind.film,
        status: MediaStatus.completed,
      );
      final second = film(
        2,
        history: [
          ActivityRecord(DateTime(2025, 1, 1), null, 'Filme assistido'),
        ],
      );
      final planned = film(3, status: MediaStatus.planned);
      final unknown = film(4);
      final anime = MediaEntry(
        id: 'anilist:1',
        title: 'Anime',
        kind: MediaKind.anime,
        status: MediaStatus.completed,
      );
      final prefs = await SharedPreferences.getInstance();
      await ArtistCreditIndex.remember(prefs, [
        (first, [actor, director, actor]),
        (second, [actor, other]),
        (planned, [other]),
        (anime, [voice]),
      ]);
      final index = await ArtistCreditIndex.read(prefs);
      final library = [first, duplicate, second, planned, unknown, anime];
      final report = ArtistStatistics.build(library, index);
      expect(report.total, 4);
      expect(report.covered, 3);
      expect(report.rows.first.artist.id, actor.id);
      expect(report.rows.first.count, 2);
      expect(report.rows.length, 3);
      expect(
        ArtistStatistics.build(
          library,
          index,
          role: ArtistRole.director,
        ).rows.single.count,
        1,
      );
      expect(
        ArtistStatistics.build(
          library,
          index,
          kind: MediaKind.anime,
        ).rows.single.artist.id,
        voice.id,
      );
      final monthly = ArtistStatistics.build(
        library,
        index,
        year: 2026,
        month: 12,
      );
      expect(monthly.total, 1);
      expect(monthly.rows.single.count, 1);
    },
  );

  test(
    'cached metadata is persisted, merges roles and does not rewrite unchanged data',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final work = film(1);
      await ArtistCreditIndex.remember(prefs, [
        (work, [actor]),
      ]);
      final original = prefs.getString(ArtistCreditIndex.key);
      await ArtistCreditIndex.remember(prefs, [
        (work, [actor]),
      ]);
      expect(prefs.getString(ArtistCreditIndex.key), original);
      await Future.wait([
        ArtistCreditIndex.remember(prefs, [
          (work, [director]),
        ]),
        ArtistCreditIndex.remember(prefs, [
          (work, [other]),
        ]),
      ]);
      final credits = ArtistCreditIndex.forWork(
        await ArtistCreditIndex.read(prefs),
        work,
      );
      expect(credits.map((c) => (c.id, c.role)).toSet(), {
        (actor.id, actor.role),
        (director.id, director.role),
        (other.id, other.role),
      });
      expect(ArtistCreditIndex.decode('invalid'), isEmpty);
    },
  );

  test(
    'bounded metadata index never stores private library contents',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final entries = [for (var i = 1; i <= 510; i++) film(i)];
      entries.last.review = 'private text';
      await ArtistCreditIndex.remember(prefs, [
        for (final e in entries) (e, [actor]),
      ]);
      final index = await ArtistCreditIndex.read(prefs);
      expect(index.length, ArtistCreditIndex.maxWorks);
      expect(
        prefs.getString(ArtistCreditIndex.key),
        isNot(contains('private text')),
      );
    },
  );
}
