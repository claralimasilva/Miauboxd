// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/work_reminders.dart';

void main() {
  testWidgets('compact bell opens editor and reflects configured reminder', (
    tester,
  ) async {
    WorkReminder? reminder;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => WorkReminderTile(
              reminder: reminder,
              globallyEnabled: true,
              onChanged: (value) => update(() => reminder = value),
              iconOnly: true,
            ),
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.notifications_none_rounded), findsOneWidget);
    await tester.tap(find.byTooltip('Configurar lembrete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Seg'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aplicar'));
    await tester.pumpAndSettle();
    expect(reminder!.weekdays, {1});
    expect(find.byIcon(Icons.notifications_active_outlined), findsOneWidget);
    await tester.tap(find.byTooltip('Editar lembrete: Seg · 19:00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remover'));
    await tester.pumpAndSettle();
    expect(reminder, isNull);
    expect(find.byTooltip('Configurar lembrete'), findsOneWidget);
  });

  test(
    'weekly reminder survives serialization and old entries stay compatible',
    () {
      final entry = MediaEntry(
        id: 'series:1',
        title: 'Série',
        kind: MediaKind.series,
        reminder: WorkReminder(hour: 20, minute: 30, weekdays: [5, 1, 3, 1]),
      );
      final restored = decodeLibrary(encodeLibrary([entry])).single;
      expect(restored.reminder!.hour, 20);
      expect(restored.reminder!.minute, 30);
      expect(restored.reminder!.weekdays, {1, 3, 5});
      expect(reminderLabel(restored.reminder!), 'Seg, Qua, Sex · 20:30');
      final legacy = entry.toJson()..remove('reminder');
      expect(MediaEntry.fromJson(legacy).toJson(), legacy);
      expect(
        () => WorkReminder(hour: 24, minute: 0, weekdays: [1]),
        throwsFormatException,
      );
      expect(
        () => WorkReminder(hour: 20, minute: 60, weekdays: [1]),
        throwsFormatException,
      );
      expect(
        () => WorkReminder(hour: 20, minute: 0, weekdays: []),
        throwsFormatException,
      );
      expect(
        () => WorkReminder(hour: 20, minute: 0, weekdays: [8]),
        throwsFormatException,
      );
    },
  );

  test(
    'scheduler excludes deleted, completed and abandoned works and respects global settings',
    () {
      final entries = [
        for (final status in MediaStatus.values)
          MediaEntry(
            id: status.name,
            title: status.name,
            kind: MediaKind.game,
            status: status,
            reminder: WorkReminder(hour: 19, minute: 15, weekdays: [2]),
          ),
        MediaEntry(id: 'none', title: 'No reminder', kind: MediaKind.film),
      ];
      expect(
        reminderRows(entries, enabled: true).map((row) => row['id']).toSet(),
        {'planned', 'active', 'paused'},
      );
      expect(reminderRows(entries, enabled: false), isEmpty);
      expect(
        reminderRows(
          entries.where((e) => e.id != 'active').toList(),
          enabled: true,
        ).any((row) => row['id'] == 'active'),
        isFalse,
      );
      expect(reminderRows(entries, enabled: true).first['minute'], 15);
    },
  );

  testWidgets(
    'reminder editor requires days and supports removal and cancellation',
    (tester) async {
      WorkReminder? reminder;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => WorkReminderTile(
                reminder: reminder,
                globallyEnabled: true,
                onChanged: (value) => update(() => reminder = value),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Lembrete personalizado'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Aplicar'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.widgetWithText(FilterChip, 'Seg'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, 'Qua'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'Seg'))
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'Qua'))
            .selected,
        isTrue,
      );
      final apply = find.widgetWithText(FilledButton, 'Aplicar');
      expect(tester.widget<FilledButton>(apply).onPressed, isNotNull);
      await tester.tap(apply);
      await tester.pumpAndSettle();
      expect(reminder!.weekdays, {1, 3});
      expect(find.text('Seg, Qua · 19:00'), findsOneWidget);
      await tester.tap(find.text('Lembrete personalizado'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(reminder!.weekdays, {1, 3});
      await tester.tap(find.text('Lembrete personalizado'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remover'));
      await tester.pumpAndSettle();
      expect(reminder, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
