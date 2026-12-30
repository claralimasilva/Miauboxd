import 'dart:async';

// EntryDialog is a legacy Flutter Material widget; match the existing tests.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';

MediaEntry work(String title) => MediaEntry(
  id: 'miauyomi:lookup',
  kind: MediaKind.book,
  title: title,
  platforms: const ['Quadrinhos'],
);

void mockMiauyomiPresence() {
  const channel = MethodChannel('com.clara.miauboxd/app');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'checkMiauyomiPresence') return 'unavailable';
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

void main() {
  test('cold link, active duplicate and latest warm request', () {
    final inbox = WorkHandoffMailbox();
    expect(inbox.offer(work('A'), 1), isTrue);
    final first = inbox.take(1)!;
    expect(inbox.current(first, 1), isTrue);
    expect(inbox.offer(work('A'), 1), isFalse);
    expect(inbox.offer(work('B'), 1), isTrue);
    expect(inbox.offer(work('B'), 1), isFalse);
    expect(inbox.current(first, 1), isFalse);
    expect(inbox.offer(work('C'), 1), isTrue);
    inbox.finish(first);
    final latest = inbox.take(1)!;
    expect(latest.work.title, 'C');
    expect(inbox.current(latest, 1), isTrue);
    expect(inbox.current(latest, 2), isFalse);
    expect(inbox.offer(work('D'), 1), isTrue);
    inbox.finish(latest);
    expect(inbox.take(2), isNull);
    expect(inbox.pending, isNull);
  });

  test('warm A to B to A cancels pending B and does not reopen A', () {
    final inbox = WorkHandoffMailbox();
    inbox.offer(work('A'), 1);
    final active = inbox.take(1)!;
    inbox.offer(work('B'), 1);
    final obsolete = inbox.pending!;
    expect(inbox.current(active, 1), isFalse);
    expect(inbox.offer(work('A'), 1), isTrue);
    expect(inbox.pending, isNull);
    expect(inbox.current(active, 1), isTrue);
    expect(inbox.offer(work('A'), 1), isFalse);
    inbox.offer(work('C'), 1);
    expect(identical(obsolete, inbox.pending), isFalse);
    expect(inbox.pending?.work.title, 'C');
    // If A already started closing before another A arrived, it must be
    // queued to reopen rather than silently leaving the user on Home.
    inbox.markActiveClosing();
    expect(inbox.offer(work('A'), 1), isTrue);
    expect(inbox.pending?.work.title, 'A');
  });

  test(
    'suspended unshown request requeues only if still latest and owner current',
    () {
      final inbox = WorkHandoffMailbox();
      inbox.offer(work('A'), 1);
      final first = inbox.take(1)!;
      inbox.requeueIfCurrent(first, 1);
      inbox.finish(first);
      final resumed = inbox.take(1)!;
      expect(resumed.work.title, 'A');
      expect(identical(resumed, first), isFalse);
      inbox.offer(work('B'), 1);
      inbox.requeueIfCurrent(resumed, 1);
      expect(inbox.pending?.work.title, 'B');
      inbox.finish(resumed);
      final second = inbox.take(1)!;
      inbox.requeueIfCurrent(second, 2);
      expect(inbox.pending, isNull);
    },
  );

  test(
    'two native notifications while reading consume latest valid target',
    () async {
      final inbox = WorkHandoffMailbox();
      final first = Completer<String?>();
      var calls = 0;
      var owner = 1;
      Future<String?> read() async {
        calls++;
        if (calls == 1) return first.future;
        return 'miauboxd://work?w=miauyomi%3Alookup&k=book&t=B';
      }

      final running = inbox.drain(
        read,
        owner: () => owner,
        current: () => true,
      );
      await inbox.drain(read, owner: () => owner, current: () => true);
      expect(inbox.consuming, isTrue);
      first.complete('miauboxd://work?w=miauyomi%3Alookup&k=book&t=A');
      await running;
      expect(calls, 2);
      expect(inbox.take(owner)?.work.title, 'B');

      final stale = Completer<String?>();
      final pending = inbox.drain(
        () => stale.future,
        owner: () => owner,
        current: () => true,
      );
      owner = 2;
      stale.complete('miauboxd://work?w=miauyomi%3Alookup&k=book&t=C');
      await pending;
      expect(inbox.pending, isNull);
    },
  );

  testWidgets(
    'handoff waits for the registered reader and does not pop a newer route',
    (tester) async {
      mockMiauyomiPresence();
      final nav = GlobalKey<NavigatorState>();
      final controller = EntryHandoffCloseController();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          home: const Scaffold(body: Text('Home')),
        ),
      );
      unawaited(
        nav.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => EntryDialog(
              kind: MediaKind.book,
              entry: work('First comic'),
              handoffCloseController: controller,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final flush = Completer<void>();
      final reader = MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Reader')),
      );
      final detach = controller.reader.attach((current) async {
        if (!current() || !reader.isCurrent) return false;
        nav.currentState!.pop();
        await reader.completed;
        await flush.future;
        return current();
      });
      unawaited(nav.currentState!.push(reader));
      await tester.pumpAndSettle();
      final overlay = MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Other route')),
      );
      unawaited(nav.currentState!.push(overlay));
      await tester.pumpAndSettle();
      expect(
        await controller.closeForHandoff(() => true),
        EntryHandoffCloseResult.deferred,
      );
      expect(find.text('Other route'), findsOneWidget);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      var finished = false;
      final closing = controller.closeForHandoff(() => true).then((result) {
        finished = true;
        return result;
      });
      await tester.pumpAndSettle();
      expect(finished, isFalse);
      expect(find.byType(EntryDialog), findsOneWidget);
      flush.complete();
      await tester.pumpAndSettle();
      expect(await closing, EntryHandoffCloseResult.closed);
      expect(find.text('Home'), findsOneWidget);
      detach();
    },
  );

  testWidgets('clean card closes only itself; another card starts from home', (
    tester,
  ) async {
    mockMiauyomiPresence();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final controller = EntryHandoffCloseController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => EntryDialog(
                  kind: MediaKind.book,
                  entry: work('A'),
                  isSaved: true,
                  handoffCloseController: controller,
                ),
              ),
              child: const Text('Home'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.byType(EntryDialog), findsOneWidget);
    expect(
      await controller.closeForHandoff(() => false),
      EntryHandoffCloseResult.deferred,
    );
    expect(find.byType(EntryDialog), findsOneWidget);
    expect(
      await controller.closeForHandoff(() => true),
      EntryHandoffCloseResult.closed,
    );
    await tester.pumpAndSettle();
    expect(find.byType(EntryDialog), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    expect(
      await controller.closeForHandoff(() => true),
      EntryHandoffCloseResult.deferred,
    );

    final nextController = EntryHandoffCloseController();
    final homeContext = tester.element(find.text('Home'));
    unawaited(
      showDialog<void>(
        context: homeContext,
        builder: (_) => EntryDialog(
          kind: MediaKind.book,
          entry: work('B'),
          isSaved: true,
          handoffCloseController: nextController,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('B'), findsWidgets);
    expect(find.text('A'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(EntryDialog), findsNothing);
    expect(find.text('Home'), findsOneWidget);
  });

  testWidgets('dirty card preserves text until explicit discard', (
    tester,
  ) async {
    mockMiauyomiPresence();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final controller = EntryHandoffCloseController();
    await tester.binding.setSurfaceSize(const Size(420, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => EntryDialog(
                  kind: MediaKind.book,
                  handoffCloseController: controller,
                ),
              ),
              child: const Text('Home'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    final titleField = find.ancestor(
      of: find.text('Título'),
      matching: find.byWidgetPredicate((widget) => widget is FormField<String>),
    );
    final field = find.descendant(
      of: titleField,
      matching: find.byType(EditableText),
    );
    expect(field, findsOneWidget);
    await tester.ensureVisible(field);
    await tester.enterText(field, 'Rascunho local');
    await tester.pump();
    final first = controller.closeForHandoff(() => true);
    await tester.pumpAndSettle();
    expect(find.text('Abrir outra obra?'), findsOneWidget);
    await tester.tap(find.text('Continuar editando'));
    await tester.pumpAndSettle();
    expect(await first, EntryHandoffCloseResult.keepEditing);
    expect(find.text('Rascunho local'), findsOneWidget);
    var current = true;
    final stale = controller.closeForHandoff(() => current);
    await tester.pumpAndSettle();
    // The library's foreground/target epoch invalidates the open confirmation.
    current = false;
    await tester.tap(find.text('Abrir sem salvar'));
    await tester.pumpAndSettle();
    expect(await stale, EntryHandoffCloseResult.deferred);
    expect(find.text('Rascunho local'), findsOneWidget);
    // Android passes through inactive and hidden before the app is paused.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(
      await controller.closeForHandoff(() => true),
      EntryHandoffCloseResult.deferred,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    final second = controller.closeForHandoff(() => true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abrir sem salvar'));
    await tester.pumpAndSettle();
    expect(await second, EntryHandoffCloseResult.closed);
    expect(find.byType(EntryDialog), findsNothing);
    expect(find.text('Home'), findsOneWidget);
  });
}
