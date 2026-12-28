// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/friends_work.dart';
import 'package:miauboxd/friends_contributions.dart';
import 'package:miauboxd/social_notifications_page.dart';
import 'package:miauboxd/friends_work_auto_sync.dart';
import 'package:miauboxd/friends_work_page.dart';
import 'package:miauboxd/catalog_screen.dart' show MediaPoster;
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_connections.dart';

const _book = FriendsWorkReference(
  'book:isbn:9780140328721',
  MediaKind.book,
  'Matilda',
);

class _FakeFriends implements FriendsWorkAccess {
  final calls = <String>[];
  var accepted = false;
  var refused = false;
  FriendsWorkProgress? published;

  @override
  Future<List<FriendsWorkGroup>> list(String user, {String? workKey}) async {
    calls.add('list:$workKey');
    if (refused) return [];
    return [
      FriendsWorkGroup(
        id: 'group',
        work: _book,
        ownerId: 'peer',
        ownerName: 'Amiga',
        accepted: accepted,
        generation: accepted ? 'generation' : null,
        members: [
          if (accepted) ...[
            const FriendsWorkMember(
              'peer',
              'Amiga',
              FriendsWorkProgress.percent(15),
            ),
            FriendsWorkMember(user, 'Eu', published),
          ],
        ],
      ),
    ];
  }

  @override
  Future<List<SocialPerson>> friends(String user, {int offset = 0}) async => [
    const SocialPerson(id: 'other', username: 'outra', name: 'Outra amiga'),
  ];

  @override
  Future<void> invite(
    String user,
    String peer,
    FriendsWorkReference work,
  ) async {
    calls.add('invite:$peer:${work.key}');
  }

  @override
  Future<void> respond(String user, String groupId, bool accept) async {
    calls.add('respond:$accept');
    accepted = accept;
    refused = !accept;
  }

  @override
  Future<void> progress(
    String user,
    String groupId,
    FriendsWorkProgress? progress,
  ) async {
    calls.add('progress:${progress?.percent}');
    published = progress;
  }
}

/// People invited before this session, as the server reports them.
class _EarlierInvites extends FriendsWorkService {
  _EarlierInvites({required this.full})
    : super(MiauCloud(MockClient((_) async => http.Response('[]', 200))));
  final bool full;
  final sent = <String>[];

  @override
  Future<List<FriendsWorkGroup>> list(String user, {String? workKey}) async =>
      const [];

  @override
  Future<List<SocialPerson>> friends(String user, {int offset = 0}) async =>
      const [
        SocialPerson(id: 'other', username: 'outra', name: 'Outra amiga'),
        SocialPerson(id: 'member', username: 'dentro', name: 'Participante'),
      ];

  @override
  Future<Map<String, bool>> invited(
    String user,
    FriendsWorkReference work,
  ) async => {'other': false, 'member': true};

  @override
  Future<void> invite(
    String user,
    String peer,
    FriendsWorkReference work,
  ) async {
    sent.add(peer);
    if (full) throw const FriendsInviteLimit();
  }
}

Future<void> _open(
  WidgetTester tester,
  FriendsWorkAccess service, {
  FriendsWorkReference? focus,
  FriendsWorkAutoSync? autoSync,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => SocialNotificationsPage(
                  user: 'me',
                  library: [
                    MediaEntry(
                      id: 'local',
                      title: 'Matilda',
                      kind: MediaKind.book,
                      bookIsbn: '9780140328721',
                      bookPercent: 42,
                    ),
                  ],
                  onOpen: (_) async {},
                  friendsFocus: focus,
                  initialFriends: true,
                  friendsService: service,
                  autoSync: autoSync,
                ),
              ),
            ),
            child: const Text('Abrir Juntos'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Abrir Juntos'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('an arrow opens only a known visible contribution', (
    tester,
  ) async {
    final service = _FakeFriends()..accepted = true;
    const note = (id: 'review-fixture', author: 'peer', review: true);
    FriendsContribution? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FriendsWorkPanel(
            service: service,
            user: 'me',
            library: const [],
            focus: _book,
            onFocus: (_) {},
            loadContributions: (user, work, members) async {
              expect(members, {'me', 'peer'});
              return [
                note,
                (id: 'legacy-post', author: note.author, review: false),
              ];
            },
            openContribution: (context, work, item) async {
              opened = item;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Abrir resenha'), findsOneWidget);
    expect(find.byTooltip('Abrir publicação ou comentário'), findsNothing);
    await tester.tap(find.byTooltip('Abrir resenha'));
    expect(opened, note);
  });

  testWidgets('a confirmed invite is labelled and cannot be sent again', (
    tester,
  ) async {
    final service = _FakeFriends();
    await _open(tester, service, focus: _book);
    final invite = find.text('Convidar amigo');
    await tester.ensureVisible(invite);
    await tester.tap(invite);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Outra amiga'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Convidar'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(invite);
    await tester.tap(invite);
    await tester.pumpAndSettle();
    expect(find.text('Convidado'), findsOneWidget);
    final row = tester.widget<ListTile>(
      find.widgetWithText(ListTile, 'Outra amiga'),
    );
    expect(row.onTap, isNull);
    expect(service.calls.where((call) => call.startsWith('invite:')).length, 1);
  });

  for (final full in [false, true]) {
    testWidgets(
      full
          ? 'the invitation limit is explained'
          : 'a lost invitation can be sent again, but not to a member',
      (tester) async {
        final service = _EarlierInvites(full: full);
        await _open(tester, service, focus: _book);
        final invite = find.text('Convidar amigo');
        await tester.ensureVisible(invite);
        await tester.tap(invite);
        await tester.pumpAndSettle();
        expect(find.text('Convidar de novo'), findsOneWidget);
        expect(
          tester
              .widget<ListTile>(find.widgetWithText(ListTile, 'Participante'))
              .onTap,
          isNull,
        );
        await tester.tap(find.text('Outra amiga'));
        await tester.pumpAndSettle();
        expect(find.text('Enviar o convite de novo?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Enviar de novo'));
        await tester.pumpAndSettle();
        expect(service.sent, ['other']);
        expect(
          find.text(
            full
                ? 'Limite de convites atingido. Tente de novo amanhã.'
                : 'Convite enviado para Outra amiga.',
          ),
          findsOneWidget,
        );
        await tester.ensureVisible(invite);
        await tester.tap(invite);
        await tester.pumpAndSettle();
        expect(
          find.text(full ? 'Convidar de novo' : 'Convidado'),
          findsOneWidget,
        );
      },
    );
  }

  test(
    'progress for an episodic work preserves season and episode numbers',
    () {
      expect(
        const FriendsWorkProgress.episode(2, 7).label(MediaKind.series),
        'Temporada 2 · Episódio 7',
      );
    },
  );

  testWidgets(
    'work poster opens details and the progress arrow stays separate',
    (tester) async {
      final service = _FakeFriends();
      MediaEntry? opened;
      FriendsWorkReference? progress;
      final local = MediaEntry(
        id: 'local',
        title: 'Matilda',
        kind: MediaKind.book,
        bookIsbn: '9780140328721',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FriendsWorkPanel(
              service: service,
              user: 'me',
              library: [local],
              onFocus: (work) => progress = work,
              onOpenWork: (entry) async {
                opened = entry;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MediaPoster), findsOneWidget);
      await tester.tap(find.byType(MediaPoster));
      await tester.pumpAndSettle();
      expect(opened?.id, local.id);
      expect(progress, isNull);
      await tester.tap(find.byTooltip('Ver convite'));
      expect(progress?.title, 'Matilda');
    },
  );

  test('linked IDs are stable and fanfics or manual titles are never sent', () {
    final entry = MediaEntry(
      id: 'different-local-instance',
      title: 'Matilda',
      kind: MediaKind.book,
      bookIsbn: '9780140328721',
    );
    expect(FriendsWorkReference.fromEntry(entry)?.key, _book.key);
    expect(
      FriendsWorkReference.fromEntry(
        MediaEntry(
          id: entry.id,
          title: entry.title,
          kind: MediaKind.book,
          bookIsbn: entry.bookIsbn,
          bookFanfic: true,
        ),
      ),
      isNull,
    );
    expect(
      FriendsWorkReference.fromEntry(
        MediaEntry(id: 'local-title', kind: MediaKind.film, title: 'Matilda'),
      ),
      isNull,
    );
    expect(
      FriendsWorkProgress.fromJson(MediaKind.series, {
        'season': 2,
        'episode': 3,
      })?.label(MediaKind.series),
      'Temporada 2 · Episódio 3',
    );
    expect(
      FriendsWorkProgress.fromJson(MediaKind.film, {
        'done': true,
      })?.label(MediaKind.film),
      'Assistido',
    );
    expect(
      FriendsWorkProgress.fromJson(MediaKind.game, {
        'done': false,
      })?.label(MediaKind.game),
      'Não jogado',
    );
  });

  test('invite title follows the server Unicode limit and strips controls', () {
    final title = '\u0000Matilda\n${List.filled(256, '📚').join()}';
    final ref = FriendsWorkReference.fromEntry(
      MediaEntry(id: 'google:Ab_cd', title: title, kind: MediaKind.book),
    )!;
    expect(ref.key, 'book:google:Ab_cd');
    expect(ref.title.runes.length, 200);
    expect(ref.title.startsWith('Matilda 📚'), isTrue);
    expect(ref.title.endsWith('📚'), isTrue);
    expect(ref.title.contains('\u0000'), isFalse);
    expect(ref.title.contains('\n'), isFalse);
    expect(
      FriendsWorkReference.fromEntry(
        MediaEntry(id: 'google:_bad', title: 'Manual', kind: MediaKind.book),
      ),
      isNull,
    );
  });

  testWidgets('open work, accept without sharing, then share or revoke', (
    tester,
  ) async {
    final service = _FakeFriends();
    await _open(tester, service);
    expect(find.text('Juntos'), findsOneWidget);
    await tester.tap(find.byTooltip('Ver convite'));
    await tester.pumpAndSettle();
    expect(find.text('15% lido'), findsNothing);
    await tester.ensureVisible(find.text('Aceitar'));
    await tester.tap(find.text('Aceitar'));
    await tester.pumpAndSettle();
    expect(service.published, isNull);
    expect(find.text('15% lido'), findsOneWidget);
    expect(find.text('Progresso não compartilhado'), findsOneWidget);
    await tester.ensureVisible(find.text('Compartilhar meu progresso'));
    await tester.tap(find.text('Compartilhar meu progresso'));
    await tester.pumpAndSettle();
    expect(service.published, isNull);
    await tester.tap(find.text('Compartilhar'));
    await tester.pumpAndSettle();
    expect(service.published?.percent, 42);
    expect(find.text('42% lido'), findsOneWidget);
    await tester.ensureVisible(find.text('Compartilhar meu progresso'));
    await tester.tap(find.text('Compartilhar meu progresso'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remover meu progresso'));
    await tester.pumpAndSettle();
    expect(service.published, isNull);
    expect(find.text('42% lido'), findsNothing);
    MiauCloud.localAccountRevision.value++;
    await tester.pumpAndSettle();
    expect(find.text('15% lido'), findsNothing);
  });

  testWidgets('focused route invites only after confirmation and can decline', (
    tester,
  ) async {
    final service = _FakeFriends();
    await _open(tester, service, focus: _book);
    expect(service.calls, ['list:${_book.key}']);
    await tester.tap(find.text('Convidar amigo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Outra amiga'));
    await tester.pumpAndSettle();
    expect(service.calls.where((c) => c.startsWith('invite')), isEmpty);
    await tester.tap(find.text('Convidar'));
    await tester.pumpAndSettle();
    expect(service.calls, contains('invite:other:${_book.key}'));
    await tester.ensureVisible(find.text('Recusar'));
    await tester.tap(find.text('Recusar'));
    await tester.pumpAndSettle();
    expect(service.calls, contains('respond:false'));
    expect(find.text('Aceitar'), findsNothing);
  });
  testWidgets('acceptance is separate from the locally persisted auto option', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({cloudLocalOwnerKey: 'me'});
    final prefs = await SharedPreferences.getInstance();
    final auto = FriendsWorkAutoSync(prefs);
    addTearDown(auto.dispose);
    final service = _FakeFriends();
    await _open(tester, service, focus: _book, autoSync: auto);
    final consent = find.widgetWithText(
      SwitchListTile,
      'Atualizar meu progresso automaticamente nesta obra',
    );
    expect(consent, findsNothing);
    await tester.ensureVisible(find.text('Aceitar'));
    await tester.tap(find.text('Aceitar'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(consent).value, isFalse);
    expect(service.published, isNull);
    await Scrollable.ensureVisible(tester.element(consent), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(consent.hitTestable(), findsOneWidget);
    await tester.tap(consent);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(consent).value, isTrue);
    final recreated = FriendsWorkAutoSync(prefs);
    addTearDown(recreated.dispose);
    expect(recreated.enabled('me', 'group', _book.key, 'generation'), isTrue);
    expect(service.published, isNull);
    await tester.tap(consent);
    await tester.pumpAndSettle();
    expect(recreated.enabled('me', 'group', _book.key, 'generation'), isFalse);
  });
}
