import 'miau_spacing.dart';
import 'platform_support.dart';
import 'app_failure.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_updater.dart';
import 'android_social_push.dart';

class AndroidServicesPanel extends StatefulWidget {
  const AndroidServicesPanel({
    super.key,
    required this.prefs,
    required this.active,
    this.onNotificationsChanged,
    this.showUpdates = true,
    this.showNotifications = true,
  });
  final SharedPreferences prefs;
  final bool active;
  final bool showUpdates;
  final bool showNotifications;
  final Future<void> Function()? onNotificationsChanged;

  @override
  State<AndroidServicesPanel> createState() => _AndroidServicesPanelState();
}

class _AndroidServicesPanelState extends State<AndroidServicesPanel> {
  static final updater = AppUpdater();
  static bool _showingUpdate = false;
  bool checking = false;
  bool started = false;
  bool get enabled => widget.prefs.getBool('notifications_enabled') ?? true;

  @override
  void initState() {
    super.initState();
    start();
  }

  @override
  void didUpdateWidget(covariant AndroidServicesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    start();
  }

  void start() {
    if (started || !widget.active || !isAndroidNative) return;
    started = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (enabled &&
          !(widget.prefs.getBool('notification_prompted') ?? false)) {
        await widget.prefs.setBool('notification_prompted', true);
        if (!mounted) return;
        await requestPermission();
      }
      if (mounted) await check(silent: true);
    });
  }

  Future<bool> requestPermission() async {
    try {
      return await AndroidSocialPush.requestPermissionAndReconcile();
    } catch (_) {
      return false;
    }
  }

  Future<void> message(String text) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Miauboxd'),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> check({bool silent = false}) async {
    if (checking) return;
    setState(() => checking = true);
    try {
      final release = await updater.check(
        preferences: widget.prefs,
        forceRefresh: !silent,
      );
      if (!mounted) return;
      if (release != null) {
        if (_showingUpdate) return;
        _showingUpdate = true;
        try {
          await showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (_) => UpdateDialog(
              update: release,
              updater: updater,
              prefs: widget.prefs,
            ),
          );
        } finally {
          _showingUpdate = false;
        }
      } else if (!silent) {
        await message('Você já está usando a versão mais recente!');
      }
    } on UpdateCheckException catch (error) {
      if (!silent) await message(error.message);
    } catch (error) {
      if (!silent) await message(AppFailure.describe(error));
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      children: [
        if (widget.showUpdates)
          ListTile(
            leading: const Icon(Icons.system_update_rounded),
            title: const Text('Verificar atualizações'),
            subtitle: const Text('Baixe novas versões pelo aplicativo'),
            onTap: checking ? null : () => check(),
            trailing: checking
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.chevron_right_rounded),
          ),
        if (widget.showNotifications) ...[
          SwitchListTile(
            secondary: const Icon(Icons.notifications_rounded),
            title: const Text('Notificações'),
            value: enabled,
            onChanged: (value) async {
              await widget.prefs.setBool('notifications_enabled', value);
              if (!mounted) return;
              setState(() {});
              if (value) {
                if (!await requestPermission()) {
                  await message(
                    'Permita notificações nas configurações do Android.',
                  );
                }
              } else {
                await AndroidSocialPush.syncDetailed(force: true);
              }
              await widget.onNotificationsChanged?.call();
            },
          ),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: const Text('Permissões de notificações'),
            subtitle: const Text('Abrir configurações do Android'),
            onTap: () async {
              try {
                await androidServices.invokeMethod<bool>(
                  'openNotificationSettings',
                );
              } catch (_) {
                await message('Não foi possível abrir as configurações.');
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.volume_up_rounded),
            title: const Text('Testar notificação'),
            enabled: enabled,
            onTap: enabled
                ? () async {
                    try {
                      if (!await requestPermission() ||
                          await androidServices.invokeMethod<bool>(
                                'testNotification',
                              ) !=
                              true) {
                        await message(
                          'Permita notificações nas configurações do Android.',
                        );
                      }
                    } catch (_) {
                      await message('Não foi possível enviar a notificação.');
                    }
                  }
                : null,
          ),
        ],
      ],
    ),
  );
}

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    required this.update,
    required this.updater,
    required this.prefs,
  });
  final ReleaseUpdate update;
  final AppUpdater updater;
  final SharedPreferences prefs;
  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool downloading = false;
  bool cancelled = false;
  double? progress;
  String? error;

  Future<void> download() async {
    setState(() {
      downloading = true;
      cancelled = false;
      error = null;
      progress = null;
    });
    try {
      await AppUpdater.rememberIntent(widget.prefs, widget.update);
      if (isAndroidNative &&
          await androidServices.invokeMethod<bool>('canInstallApk') != true) {
        await androidServices.invokeMethod<bool>('openInstallSettings');
        if (mounted) {
          setState(() {
            downloading = false;
            error = 'Permita instalar apps desta fonte, volte e toque em Retomar atualização.';
          });
        }
        return;
      }
      // Do not install a silently superseded or republished release.
      final fresh = await widget.updater.check(
        preferences: widget.prefs,
        forceRefresh: true,
      );
      if (fresh == null ||
          AppUpdater.intentIdentity(fresh) !=
              AppUpdater.intentIdentity(widget.update)) {
        await AppUpdater.clearIntent(widget.prefs);
        throw const FormatException(
          'A versão disponível mudou. Verifique as atualizações novamente.',
        );
      }
      await widget.updater.install(
        fresh,
        progress: (value) {
          if (mounted) setState(() => progress = value);
        },
        cancelled: () => cancelled || !mounted,
      );
      if (mounted) {
        setState(() => downloading = false);
        Navigator.pop(context);
      }
    } catch (failure) {
      if (cancelled) await AppUpdater.clearIntent(widget.prefs);
      if (mounted) {
        setState(() {
          downloading = false;
          error = cancelled
              ? 'Download cancelado.'
              : failure is FormatException
              ? failure.message
              : 'Falha na atualização. Confira a conexão e a permissão de instalação do Android.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !downloading,
    child: AlertDialog(
      title: Text('Nova versão ${widget.update.version}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'O que mudou',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                widget.update.notes.isEmpty
                    ? 'As notas desta versão não foram publicadas.'
                    : widget.update.notes
                          .split('\n')
                          .where(
                            (line) =>
                                !line.toLowerCase().contains('full changelog'),
                          )
                          .map(
                            (line) => line.replaceFirst(RegExp(r'^#+\s*'), ''),
                          )
                          .join('\n'),
              ),
              const SizedBox(height: 12),
              const Text(
                'O APK será baixado e validado antes de abrir o instalador Android.',
              ),
              if (downloading) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(value: progress),
                if (progress != null) Text('${(progress! * 100).round()}%'),
              ],
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: [
        TextButton(
          onPressed: () async {
            if (downloading) {
              setState(() => cancelled = true);
            } else {
              await AppUpdater.clearIntent(widget.prefs);
              if (context.mounted) Navigator.pop(context);
            }
          },
          child: Text(downloading ? 'Cancelar download' : 'Depois'),
        ),
        FilledButton(
          onPressed: downloading ? null : download,
          child: Text(
            AppUpdater.hasIntent(widget.prefs, widget.update)
                ? 'Retomar atualização'
                : 'Baixar e instalar',
          ),
        ),
      ],
    ),
  );
}
