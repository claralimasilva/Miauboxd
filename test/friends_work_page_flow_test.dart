// Real Flutter widgets, two synthetic identities, in-memory backend.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/friends_work.dart';
import 'package:miauboxd/social_notifications_page.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_connections.dart';

const work = FriendsWorkReference(
  'book:isbn:9780123456789',
  MediaKind.book,
  'Livro fictício',
);

class _Fixture implements FriendsWorkAccess {
  bool invited = false;
  bool accepted = false;
  final positions = <String, FriendsWorkProgress?>{};
  final calls = <String>[];

  @override
  Future<List<FriendsWorkGroup>> list(String user, {String? workKey}) async =>
      !invited || (workKey != null && workKey != work.key)
      ? []
      : [
          FriendsWorkGroup(
            id: 'group',
            work: work,
            ownerId: 'a',
            ownerName: 'Ana Teste',
            accepted: user == 'a' || accepted,
            members: user == 'b' && !accepted
                ? []
                : [
                    FriendsWorkMember('a', 'Ana Teste', positions['a']),
                    if (accepted)
                      FriendsWorkMember('b', 'Bia Teste', positions['b']),
                  ],
          ),
        ];

  @override
  Future<List<SocialPerson>> friends(String user, {int offset = 0}) async => [
    const SocialPerson(
      id: 'b',
      username: 'biateste',
      name: 'Bia Teste',
      accepted: true,
    ),
  ];

  @override
  Future<void> invite(
    String user,
    String peer,
    FriendsWorkReference ref,
  ) async {
    expect((user, peer, ref.key), ('a', 'b', work.key));
    calls.add('invite');
    invited = true;
    accepted = false;
  }

  @override
  Future<void> respond(String user, String groupId, bool accept) async {
    expect((user, groupId), ('b', 'group'));
    calls.add('respond:$accept');
    accepted = accept;
    if (!accept) {
      invited = false;
    }
  }

  @override
  Future<void> progress(
    String user,
    String groupId,
    FriendsWorkProgress? progress,
  ) async {
    expect(groupId, 'group');
    calls.add('progress:$user:${progress?.percent}');
    positions[user] = progress;
  }
}

void main() {
  testWidgets('Community invitation, consent, 74%, withdrawal and decline', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _Fixture();

    Future<void> open(String user, {bool focused = false}) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        MaterialApp(
          home: SocialNotificationsPage(
            user: user,
            library: const [],
            onOpen: (_) async {},
            friendsFocus: focused ? work : null,
            initialFriends: true,
            friendsService: api,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Comunidade'), findsOneWidget);
      expect(find.text('Juntos'), findsOneWidget);
    }

    Future<void> tap(String label) async {
      final target = find.text(label);
      expect(target, findsOneWidget);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> invite() async {
      await tap('Convidar amigo');
      await tap('Bia Teste');
      expect(find.text('Enviar convite?'), findsOneWidget);
      await tap('Convidar');
    }

    Future<void> share(String percent) async {
      await tap('Compartilhar meu progresso');
      await tester.enterText(find.byType(TextFormField), percent);
      await tap('Compartilhar');
    }

    await open('a', focused: true);
    await tap('Convidar amigo');
    await tap('Bia Teste');
    await tap('Cancelar');
    expect(api.calls, isEmpty);

    await invite();
    await share('42');
    expect(find.text('42% lido'), findsOneWidget);
    expect(api.calls, ['invite', 'progress:a:42']);

    await open('b');
    await tester.tap(find.byTooltip('Ver convite'));
    await tester.pumpAndSettle();
    expect(find.text('Aceitar'), findsOneWidget);
    expect(find.text('42% lido'), findsNothing);
    expect(find.text('Compartilhar meu progresso'), findsNothing);
    await tap('Aceitar');
    expect(find.text('42% lido'), findsOneWidget);
    expect(find.text('Progresso não compartilhado'), findsOneWidget);
    expect(api.calls, ['invite', 'progress:a:42', 'respond:true']);

    await share('101');
    expect(find.text('Use um número de 0 a 100.'), findsOneWidget);
    expect(api.positions['b'], isNull);
    await tester.enterText(find.byType(TextFormField), '74');
    await tap('Compartilhar');
    expect(find.text('74% lido'), findsOneWidget);

    await open('a', focused: true);
    expect(find.text('74% lido'), findsOneWidget);
    await open('b', focused: true);
    await tap('Compartilhar meu progresso');
    await tap('Remover meu progresso');
    expect(find.text('74% lido'), findsNothing);
    expect(find.text('Progresso não compartilhado'), findsOneWidget);

    await open('a', focused: true);
    expect(find.text('74% lido'), findsNothing);
    // Independent fresh invitation, to exercise the recipient's decline action.
    api.invited = false;
    api.accepted = false;
    await open('a', focused: true);
    await invite();
    await open('b');
    await tester.tap(find.byTooltip('Ver convite'));
    await tester.pumpAndSettle();
    await tap('Recusar');
    expect(find.text('Aceitar'), findsNothing);
    expect(api.calls.last, 'respond:false');
  });

  testWidgets('a tapped invitation opens its work once, or just the tab', (
    tester,
  ) async {
    final api = _Fixture()..invited = true;
    Future<void> open(String group) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          home: SocialNotificationsPage(
            user: 'b',
            onOpen: (_) async {},
            initialFriends: true,
            friendsGroup: group,
            friendsService: api,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await open('group');
    expect(
      find.text('Ana Teste quer acompanhar esta obra com você.'),
      findsOneWidget,
    );
    expect(find.text('Aceitar'), findsOneWidget);
    await tester.tap(find.text('Todas as obras'));
    await tester.pumpAndSettle();
    expect(find.text('Aceitar'), findsNothing);
    expect(find.byTooltip('Ver convite'), findsOneWidget);

    await open('answered-or-removed');
    expect(find.text('Aceitar'), findsNothing);
    expect(find.byTooltip('Ver convite'), findsOneWidget);

    api.invited = false;
    await open('group');
    expect(find.textContaining('Participe de um convite'), findsOneWidget);
    expect(api.calls, isEmpty, reason: 'opening never answers');
  });
}
