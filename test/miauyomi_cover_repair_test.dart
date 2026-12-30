import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/miauyomi_cover_repair.dart';

const _poster =
    'https://s4.anilist.co/file/anilistcdn/media/manga/cover/large/bx42-test.jpg';
const _linkA = '10000000-0000-4000-8000-000000000001';
const _linkB = '10000000-0000-4000-8000-000000000002';

MediaEntry work({
  List<String> ids = const ['anilist:manga:42'],
  String poster = '',
}) => MediaEntry(
  id: 'miauyomi-native:20000000-0000-4000-8000-000000000001',
  incarnationId: '30000000-0000-4000-8000-000000000001',
  title: 'Obra sintética',
  kind: MediaKind.book,
  externalIds: ids,
  platforms: const ['Quadrinhos'],
  status: MediaStatus.active,
  progress: 8,
  total: 20,
  review: 'Minha avaliação',
  poster: poster,
  history: [ActivityRecord(DateTime.utc(2026, 12, 30), 8, 'Leitura')],
);

MediaEntry fetched({
  String id = 'anilist:manga:42',
  String poster = _poster,
  List<String>? externalIds,
}) => MediaEntry(
  id: id,
  title: 'Resposta pública',
  kind: MediaKind.book,
  source: 'AniList',
  poster: poster,
  externalIds: externalIds ?? [id],
);

Future<VerifiedMiauyomiPoster?> verified(MediaEntry entry) =>
    lookupMissingMiauyomiCover(
      entry,
      details: (query) async {
        expect(query.id, 'anilist:manga:42');
        expect(query.title, 'Quadrinho');
        expect(query.sourceUrl, isEmpty);
        expect(query.externalIds, isEmpty);
        return fetched();
      },
      current: () => true,
    );

void main() {
  test(
    'only verified exact ID and matching provider cover are eligible',
    () async {
      final entry = work();
      expect((await verified(entry))!.url, _poster);
      for (final invalid in [
        fetched(id: 'anilist:manga:43'),
        fetched(poster: _poster.replaceFirst('bx42', 'bx43')),
        fetched(poster: 'https://other.example.invalid/x.jpg'),
        fetched(poster: '$_poster?key=private'),
        fetched(externalIds: ['anilist:manga:42', 'anilist:manga:43']),
      ]) {
        expect(
          await lookupMissingMiauyomiCover(
            entry,
            details: (_) async => invalid,
            current: () => true,
          ),
          isNull,
        );
      }
      expect(missingMiauyomiCoverIdentity(work(ids: [])), isNull);
      expect(
        missingMiauyomiCoverIdentity(
          work(ids: const ['anilist:manga:42', 'anilist:manga:43']),
        ),
        isNull,
      );
      expect(missingMiauyomiCoverIdentity(work(poster: _poster)), isNull);
    },
  );

  test(
    'explicit preview commits only poster and rechecks the same active link',
    () async {
      final entry = work();
      final expected = entry.toJson();
      var links = 0;
      var saves = 0;
      final result = await repairMissingMiauyomiCover(
        entry: entry,
        current: () => true,
        activeLink: () async {
          links++;
          return _linkA;
        },
        galleryPresence: () async => false,
        lookup: () => verified(entry),
        confirm: (poster) async {
          expect(poster.url, _poster);
          expect(links, 1);
          return true;
        },
        save: (previous, next) async {
          saves++;
          expect(links, 2);
          expect(previous.toJson(), expected);
          expect(next.toJson(), {...expected, 'poster': _poster});
          return true;
        },
      );
      expect(result, MiauyomiCoverRepairResult.saved);
      expect(saves, 1);
      expect(entry.toJson(), expected);
    },
  );

  test('confirmed save remains successful when parent rebuilds', () async {
    final entry = work();
    for (final rebuild in [false, true]) {
      var current = true;
      var presentations = 0;
      var saves = 0;
      final result = await repairMissingMiauyomiCover(
        entry: entry,
        current: () => current,
        activeLink: () async => _linkA,
        galleryPresence: () async => false,
        lookup: () => verified(entry),
        confirm: (_) async => true,
        save: (previous, next) async {
          saves++;
          expect(previous.toJson(), entry.toJson());
          expect(next.poster, _poster);
          if (rebuild) current = false;
          return true;
        },
        onSavedCurrent: (next) {
          presentations++;
          expect(next.poster, _poster);
        },
      );
      expect(result, MiauyomiCoverRepairResult.saved);
      expect(saves, 1);
      expect(presentations, rebuild ? 0 : 1);
    }
  });

  test(
    'no link, local cover or unknown gallery never performs lookup',
    () async {
      final entry = work();
      var lookups = 0;
      var previews = 0;
      var saves = 0;
      var galleryChecks = 0;
      for (final gallery in [true, null]) {
        final result = await repairMissingMiauyomiCover(
          entry: entry,
          current: () => true,
          activeLink: () async => _linkA,
          galleryPresence: () async => gallery,
          lookup: () async {
            lookups++;
            return verified(entry);
          },
          confirm: (_) async {
            previews++;
            return true;
          },
          save: (_, _) async {
            saves++;
            return true;
          },
        );
        expect(result, MiauyomiCoverRepairResult.unavailable);
      }
      expect(
        await repairMissingMiauyomiCover(
          entry: entry,
          current: () => true,
          activeLink: () async => null,
          galleryPresence: () async {
            galleryChecks++;
            return false;
          },
          lookup: () async {
            lookups++;
            return verified(entry);
          },
          confirm: (_) async {
            previews++;
            return true;
          },
          save: (_, _) async {
            saves++;
            return true;
          },
        ),
        MiauyomiCoverRepairResult.unavailable,
      );
      expect(lookups, 0);
      expect(previews, 0);
      expect(saves, 0);
      expect(galleryChecks, 0);
    },
  );

  test(
    'cancel, changed link, stale account, and new local cover do not save',
    () async {
      final entry = work();
      for (final mode in ['cancel', 'link', 'account', 'gallery']) {
        var current = true;
        var links = 0;
        var galleryChecks = 0;
        var saves = 0;
        final result = await repairMissingMiauyomiCover(
          entry: entry,
          current: () => current,
          activeLink: () async {
            links++;
            return mode == 'link' && links > 1 ? _linkB : _linkA;
          },
          galleryPresence: () async {
            galleryChecks++;
            return mode == 'gallery' && galleryChecks > 1;
          },
          lookup: () => verified(entry),
          confirm: (_) async {
            if (mode == 'account') current = false;
            return mode != 'cancel';
          },
          save: (_, _) async {
            saves++;
            return true;
          },
        );
        expect(
          result,
          mode == 'cancel'
              ? MiauyomiCoverRepairResult.cancelled
              : mode == 'gallery'
              ? MiauyomiCoverRepairResult.unavailable
              : MiauyomiCoverRepairResult.stale,
        );
        expect(saves, 0);
        expect(entry.poster, isEmpty);
      }
    },
  );
}
