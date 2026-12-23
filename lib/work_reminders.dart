import 'miau_spacing.dart';
import 'platform_support.dart';

import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_updater.dart';
import 'library.dart';
import 'web_push_schedule.dart';

const reminderDays = ['Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb', 'Dom'];

String reminderLabel(WorkReminder reminder) {
  final days = reminder.weekdays.toList()..sort();
  final hour = reminder.hour.toString().padLeft(2, '0');
  final minute = reminder.minute.toString().padLeft(2, '0');
  return '${days.length == 7 ? 'Todos os dias' : days.map((day) => reminderDays[day - 1]).join(', ')} · $hour:$minute';
}

bool reminderEligible(MediaEntry entry) =>
    entry.reminder != null &&
    entry.status != MediaStatus.completed &&
    entry.status != MediaStatus.dropped &&
    !entry.isSoftware;

List<Map<String, Object?>> reminderRows(
  List<MediaEntry> entries, {
  required bool enabled,
}) => [
  if (enabled)
    for (final entry in entries)
      if (reminderEligible(entry))
        {
          'id': entry.id,
          'title': entry.title,
          'kind': entry.kind.name,
          ...entry.reminder!.toJson(),
        },
];

Future<bool> syncWorkReminders(
  List<MediaEntry> entries,
  SharedPreferences prefs, {
  bool force = false,
}) async {
  if (isWebRuntime) {
    return WebPushSchedule.sync(
      'reminder',
      webReminderEvents(
        entries,
        DateTime.now(),
        enabled: prefs.getBool('notifications_enabled') ?? true,
      ),
      prefs,
    );
  }
  if (!isAndroidNative) return true;
  try {
    return await androidServices.invokeMethod<bool>('scheduleWorkReminders', {
          'json': jsonEncode(
            reminderRows(
              entries,
              enabled: prefs.getBool('notifications_enabled') ?? true,
            ),
          ),
          'force': force,
        }) ??
        false;
  } catch (_) {
    return false;
  }
}

class WorkReminderTile extends StatelessWidget {
  const WorkReminderTile({
    super.key,
    required this.reminder,
    required this.globallyEnabled,
    required this.onChanged,
    this.iconOnly = false,
    this.iconStyle,
    this.enabled = true,
  });
  final WorkReminder? reminder;
  final bool globallyEnabled;
  final ValueChanged<WorkReminder?> onChanged;

  final bool iconOnly;
  final ButtonStyle? iconStyle;
  final bool enabled;

  Future<void> _edit(BuildContext context) async {
    final result = await showDialog<({WorkReminder? reminder})>(
      context: context,
      builder: (_) =>
          _ReminderDialog(initial: reminder, globallyEnabled: globallyEnabled),
    );
    if (context.mounted && result != null) onChanged(result.reminder);
  }

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      reminder == null
          ? Icons.notifications_none_rounded
          : Icons.notifications_active_outlined,
    );
    if (iconOnly) {
      return IconButton.filled(
        style: iconStyle,
        tooltip: reminder == null
            ? 'Configurar lembrete'
            : 'Editar lembrete: ${reminderLabel(reminder!)}',
        icon: icon,
        onPressed: enabled ? () => _edit(context) : null,
      );
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: icon,
      title: const Text('Lembrete personalizado'),
      subtitle: Text(
        reminder == null ? 'Escolher dias e horário' : reminderLabel(reminder!),
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: enabled ? () => _edit(context) : null,
    );
  }
}

class _ReminderDialog extends StatefulWidget {
  const _ReminderDialog({required this.initial, required this.globallyEnabled});
  final WorkReminder? initial;
  final bool globallyEnabled;

  @override
  State<_ReminderDialog> createState() => _ReminderDialogState();
}

class _ReminderDialogState extends State<_ReminderDialog> {
  late final days = <int>{...?widget.initial?.weekdays};
  late TimeOfDay time = TimeOfDay(
    hour: widget.initial?.hour ?? 19,
    minute: widget.initial?.minute ?? 0,
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Lembrete personalizado'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Em quais dias você quer receber o lembrete?'),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (var i = 0; i < 7; i++)
                FilterChip(
                  label: Text(reminderDays[i]),
                  selected: days.contains(i + 1),
                  onSelected: (value) => setState(() {
                    if (value) {
                      days.add(i + 1);
                    } else {
                      days.remove(i + 1);
                    }
                  }),
                ),
            ],
          ),
          TextButton(
            onPressed: () => setState(() => days.addAll([1, 2, 3, 4, 5, 6, 7])),
            child: const Text('Todos os dias'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.schedule_rounded),
            title: const Text('Horário'),
            trailing: Text(
              MaterialLocalizations.of(context)
                  .formatTimeOfDay(time, alwaysUse24HourFormat: true),
            ),
            onTap: () async {
              final picked = await showTimePicker(
                context: context,
                initialTime: time,
              );
              if (mounted && picked != null) setState(() => time = picked);
            },
          ),
          if (!widget.globallyEnabled)
            const Text(
              'As notificações estão desativadas nos Ajustes. Ative-as para receber lembretes.',
            ),
          const Text(
            'O lembrete começa após salvar a obra. Obras concluídas ou abandonadas não recebem avisos. O Android pode atrasar notificações.',
          ),
        ],
      ),
    ),
    actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
    actions: [
      if (widget.initial != null)
        TextButton(
          onPressed: () => Navigator.pop(context, (reminder: null)),
          child: const Text('Remover'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: days.isEmpty
            ? null
            : () => Navigator.pop(context, (
                reminder: WorkReminder(
                  hour: time.hour,
                  minute: time.minute,
                  weekdays: days,
                ),
              )),
        child: const Text('Aplicar'),
      ),
    ],
  );
}

class WorkRemindersPage extends StatelessWidget {
  const WorkRemindersPage({
    super.key,
    required this.entries,
    required this.onOpen,
  });
  final List<MediaEntry> entries;
  final Future<void> Function(MediaEntry) onOpen;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Lembretes por obra')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Configure ou remova lembretes nos detalhes de cada obra.'),
        for (final entry in entries.where((entry) => entry.reminder != null))
          ListTile(
            leading: Icon(
              reminderEligible(entry)
                  ? Icons.notifications_active_outlined
                  : Icons.notifications_off_outlined,
            ),
            title: Text(entry.title),
            subtitle: Text(
              '${reminderLabel(entry.reminder!)}${reminderEligible(entry) ? '' : ' · Pausado pelo status'}',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () async {
              await onOpen(entry);
              if (context.mounted) Navigator.pop(context);
            },
          ),
        if (!entries.any((entry) => entry.reminder != null))
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Nenhum lembrete configurado.'),
          ),
      ],
    ),
  );
}
