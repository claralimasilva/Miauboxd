import 'dart:async';

import 'app_failure.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';
import 'cloud_backup.dart';
import 'integration_credential_backup.dart';
import 'miau_auth_dialog.dart';
import 'google_mark.dart';
import 'miau_oauth_browser.dart';
import 'miau_spacing.dart';
import 'web_push_devices.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A delayed local-only snapshot may update the account display, never an
/// action in flight or a newer account view.
class MiauAccountViewRefresh {
  int _generation = 0;

  void invalidate() => _generation++;

  Future<void> run({
    required Future<Map<String, dynamic>?> Function() readSnapshot,
    required bool Function() canApply,
    required void Function(Map<String, dynamic>?) apply,
  }) async {
    final generation = ++_generation;
    final snapshot = await readSnapshot();
    if (generation == _generation && canApply()) apply(snapshot);
  }
}

class CloudBackupPanel extends StatefulWidget {
  const CloudBackupPanel({
    super.key,
    required this.entries,
    required this.restore,
    this.accountOnly = false,
    this.resetLocal,
    this.onSignedOut,
    this.onConnected,
    this.onSyncNow,
  });
  final bool accountOnly;
  final Future<bool> Function()? resetLocal;
  final VoidCallback? onSignedOut;
  final VoidCallback? onConnected;
  final Future<void> Function()? onSyncNow;
  final List<MediaEntry> entries;
  final Future<bool> Function(List<MediaEntry>) restore;
  @override
  State<CloudBackupPanel> createState() => _CloudBackupPanelState();
}

class _CloudBackupPanelState extends State<CloudBackupPanel> {
  final client = http.Client();
  late final cloud = MiauCloud(client);
  final _sessionRefresh = MiauAccountViewRefresh();
  bool _loadingSession = false;
  bool busy = false;
  bool sessionReady = false;
  bool automatic = false;
  String autoStatus = '';
  String credentialStatus = '';
  String message = '';
  @override
  void initState() {
    super.initState();
    MiauCloud.localAccountRevision.addListener(_accountChanged);
    loadSession();
  }

  void _accountChanged() {
    _sessionRefresh.invalidate();
    if (!busy && !_loadingSession && sessionReady) {
      unawaited(_refreshLocalSession());
    }
  }

  Future<void> _refreshLocalSession() async {
    final revision = MiauCloud.localAccountRevision.value;
    // Use a separate MiauCloud for this local read. readSession() resets its
    // instance field before awaiting secure storage.
    try {
      final snapshot = MiauCloud(
        client,
        secure: cloud.secure,
        oauth: cloud.oauth,
      );
      await _sessionRefresh.run(
        readSnapshot: () async {
          await snapshot.readSession();
          return snapshot.session;
        },
        canApply: () =>
            mounted &&
            !busy &&
            !_loadingSession &&
            sessionReady &&
            revision == MiauCloud.localAccountRevision.value,
        apply: (session) => setState(() => cloud.session = session),
      );
    } catch (_) {
      // A later explicit account check remains available.
    }
  }

  Future<void> loadSession() async {
    if (_loadingSession) return;
    _loadingSession = true;
    final revisionAtStart = MiauCloud.localAccountRevision.value;
    _sessionRefresh.invalidate();
    // Reading the persisted session must not be skipped while a backup is running.
    if (mounted) {
      setState(() {
        sessionReady = false;
        message = '';
      });
    }
    try {
      await cloud.readSession();
      var recoveredOAuth = false;
      var recoveredReconnection = false;
      final oauth = cloud.oauth;
      if (oauth != null &&
          (kIsWeb
              ? const bool.fromEnvironment('MIAU_OAUTH_WEB_ENABLED') &&
                    MiauOAuthBrowser.available
              : defaultTargetPlatform == TargetPlatform.android)) {
        try {
          final Uri? callback;
          if (kIsWeb) {
            callback = MiauOAuthBrowser.consume(oauth.redirectUri);
          } else {
            const channel = MethodChannel('com.clara.miauboxd/app');
            final raw = await channel.invokeMethod<String>(
              'consumeOAuthCallback',
            );
            callback = raw == null ? null : Uri.parse(raw);
          }
          if (callback != null &&
              (cloud.userId == null || await cloud.hasPendingReconnection())) {
            recoveredReconnection = await cloud.completeOAuth(callback);
            recoveredOAuth = !recoveredReconnection;
          }
        } catch (error) {
          await cloud.cancelOAuth();
          if (mounted) {
            setState(
              () => message = error is CloudFailure ? error.message : 'O acesso pelo navegador não foi concluído. Tente novamente.',
            );
          }
        }
      }
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          automatic = cloudAutomaticEnabled(prefs);
          autoStatus = prefs.getString(cloudStatusKey) ?? '';
          credentialStatus = cloud.userId == null
              ? ''
              : (prefs.getString(cloudCredentialStatusKey(cloud.userId!)) ??
                    '');
          sessionReady = true;
          if (recoveredReconnection) {
            message = 'Conta Miau reconectada. Sua biblioteca foi preservada.';
          }
        });
        if (recoveredOAuth) {
          await firstBackup();
          if (mounted) {
            setState(() => automatic = cloudAutomaticEnabled(prefs));
            widget.onConnected?.call();
          }
        } else if (cloud.userId != null) {
          widget.onConnected?.call();
        }
      }
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              message = 'Não foi possível verificar a conta. Tente novamente.',
        );
      }
    } finally {
      _loadingSession = false;
      if (mounted && revisionAtStart != MiauCloud.localAccountRevision.value) {
        _accountChanged();
      }
    }
  }

  @override
  void dispose() {
    _sessionRefresh.invalidate();
    MiauCloud.localAccountRevision.removeListener(_accountChanged);
    client.close();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    if (cloudOperationBusy) {
      setState(
        () => message =
            'Sincronização em andamento. Tente novamente em instantes.',
      );
      return;
    }
    final revisionAtStart = MiauCloud.localAccountRevision.value;
    _sessionRefresh.invalidate();
    cloudOperationBusy = true;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await cloud.readSession();
      await action();
    } on CloudFailure catch (e) {
      if (mounted) setState(() => message = e.message);
    } catch (error) {
      if (mounted) setState(() => message = AppFailure.describe(error));
    } finally {
      cloudOperationBusy = false;
      if (mounted) {
        setState(() => busy = false);
        if (revisionAtStart != MiauCloud.localAccountRevision.value) {
          _accountChanged();
        }
      }
    }
  }

  Future<void> syncNow() async {
    if (busy || widget.onSyncNow == null) return;
    if (cloudOperationBusy) {
      setState(
        () => message =
            'Sincronização em andamento. Tente novamente em instantes.',
      );
      return;
    }
    final revisionAtStart = MiauCloud.localAccountRevision.value;
    _sessionRefresh.invalidate();
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await widget.onSyncNow!();
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          autoStatus = prefs.getString(cloudStatusKey) ?? '';
          credentialStatus = cloud.userId == null
              ? ''
              : (prefs.getString(cloudCredentialStatusKey(cloud.userId!)) ??
                    '');
          message = autoStatus;
        });
      }
    } on CloudFailure catch (error) {
      if (mounted) setState(() => message = error.message);
    } catch (error) {
      if (mounted) setState(() => message = AppFailure.describe(error));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (revisionAtStart != MiauCloud.localAccountRevision.value) {
          _accountChanged();
        }
      }
    }
  }

  Future<bool> confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirmar'),
            ),
          ],
        ),
      ) ==
      true;
  Future<void> login(bool create, {bool centralOnly = false}) async {
    if (cloud.userId != null) {
      if (mounted) setState(() => message = 'Conta Miau conectada.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => MiauAuthDialog(
        cloud: cloud,
        mode: create ? MiauAuthMode.signUp : MiauAuthMode.signIn,
        centralOnly: centralOnly,
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => message = 'Conta Miau conectada. Protegendo dados locais…');
    await firstBackup();
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() => automatic = cloudAutomaticEnabled(prefs));
      widget.onConnected?.call();
    }
  }

  Future<void> reconnectAccount() async {
    if (!await showMiauReconnectDialog(context, cloud) || !mounted) return;
    final owner = cloud.userId;
    final verifiedRevision = MiauCloud.localAccountRevision.value;
    if (owner == null) {
      throw const CloudFailure('A conta atual mudou. Tente novamente.');
    }
    await cloud.requireAccount(expectedUser: owner);
    if (!mounted) return;
    if (verifiedRevision != MiauCloud.localAccountRevision.value ||
        cloud.oauth == null ||
        cloud.session?['oauth_client_id'] != cloud.oauth!.clientId) {
      throw const CloudFailure('A conta atual mudou. Tente novamente.');
    }
    setState(
      () => message = 'Conta Miau reconectada. Sua biblioteca foi preservada.',
    );
    widget.onConnected?.call();
  }

  Future<void> firstBackup() async {
    final user = await cloud.requireAccount();
    final prefs = await SharedPreferences.getInstance();
    try {
      if (!await markFirstCloudBackupPending(prefs, user)) {
        if (mounted) {
          setState(
            () => message = 'Conta conectada. Dados locais vinculados a outra conta; nenhum backup foi enviado automaticamente.',
          );
        }
        return;
      }
      if (await restoreEmptyAccount(
        cloud,
        widget.entries,
        prefs,
        user: user,
        restore: widget.restore,
      )) {
        await syncCredentialCompanion(cloud, user, prefs);
        if (mounted) {
          setState(() {
            message = 'Conta conectada. Seu backup foi restaurado.';
            credentialStatus =
                prefs.getString(cloudCredentialStatusKey(user)) ?? '';
          });
        }
        return;
      }
      final result = await preserveFirstCloudBackup(
        cloud,
        List.of(widget.entries),
        prefs,
        user: user,
      );
      if (result == FirstCloudBackup.saved ||
          result == FirstCloudBackup.alreadySaved) {
        await syncCredentialCompanion(cloud, user, prefs);
      }
      if (mounted) {
        setState(
          () => credentialStatus =
              prefs.getString(cloudCredentialStatusKey(user)) ?? '',
        );
      }
      if (!mounted) return;
      setState(
        () => message = switch (result) {
          FirstCloudBackup.saved =>
            'Conta conectada. Sua biblioteca e dados anteriores foram salvos.',
          FirstCloudBackup.alreadySaved =>
            'Conta Miau conectada. Backup já protegido.',
          FirstCloudBackup.remoteExists => 'Conta conectada. Já existe um backup na nuvem. Seus dados locais foram preservados; use Mesclar dispositivos em Ajustes.',
          FirstCloudBackup.otherOwner => 'Conta conectada. Dados locais vinculados a outra conta; nenhum backup foi enviado automaticamente.',
        },
      );
    } catch (_) {
      if (prefs.getString(cloudLocalOwnerKey) == user &&
          prefs.getBool(cloudFirstPendingKey(user)) == true) {
        await deferCloudRetry(prefs, user);
        await prefs.setString(
          cloudStatusKey,
          'Backup pendente. Tentaremos novamente automaticamente.',
        );
      }
      if (mounted) {
        setState(
          () => message = 'Conta conectada. Seus dados locais estão seguros; o primeiro backup será tentado novamente automaticamente.',
        );
      }
    }
  }

  Future<void> signOutAndReset() async {
    final user = await cloud.requireAccount();
    final prefs = await SharedPreferences.getInstance();
    if (widget.resetLocal == null) return;
    if (!mounted ||
        !await confirm(
          'Sair da Conta Miau?',
          'O backup será conferido e os dados pessoais deste Miauboxd serão removidos do aparelho. Seu perfil e backup continuam na nuvem. Ao entrar novamente, a biblioteca será restaurada. As chaves e autorizações válidas das integrações também serão recuperadas.',
        )) {
      return;
    }
    if (!mounted) return;
    final original = cloudDigest(cloudPayload(widget.entries, prefs));
    await protectBeforeLogout(
      cloud,
      List.of(widget.entries),
      prefs,
      user: user,
    );
    if (!await prefs.setString(cloudLocalOwnerKey, user)) {
      throw const CloudFailure('Não foi possível vincular o backup.');
    }
    await IntegrationCredentialBackup(cloud).sync(user, prefs);
    await cloud.requireAccount(expectedUser: user);
    if (!mounted ||
        cloudDigest(cloudPayload(widget.entries, prefs)) != original) {
      throw const CloudFailure('A biblioteca mudou. Tente sair novamente.');
    }
    if (kIsWeb && webPushEnabled) {
      await WebPushDevices(cloud).disableCurrent();
    }
    if (!await prefs.setBool(cloudResetPendingKey, true)) {
      throw const CloudFailure('Não foi possível preparar a saída.');
    }
    if (!await widget.resetLocal!()) {
      await prefs.remove(cloudResetPendingKey);
      throw const CloudFailure(
        'Não foi possível limpar o aparelho agora. O backup está protegido; tente novamente.',
      );
    }
    await cloud.signOut();
    await prefs.remove(cloudResetPendingKey);
    if (mounted) {
      setState(() {
        automatic = false;
        message = 'Conta desconectada. Seu backup está seguro.';
      });
    }
    widget.onSignedOut?.call();
  }

  Future<void> upload() async {
    final user = await cloud.requireAccount();
    final accountRevision = MiauCloud.localAccountRevision.value;
    final snapshot = await cloud.fetch(expectedUser: user);
    if (!mounted) return;
    if (!await confirm(
      'Enviar backup?',
      (snapshot == null
              ? 'Uma cópia da biblioteca, metas, coleções e medalhas será guardada na sua conta. Integrações são sincronizadas separadamente.'
              : 'A cópia atual da nuvem será substituída pela biblioteca deste aparelho. Conflitos de integrações são decididos separadamente.') +
          (widget.entries.any((e) => isNativeMiauyomiRecord(e.id))
              ? '\n\nObras do Miauyomi mantidas neste aparelho podem voltar ao backup, sem reativar os vínculos anteriores.'
              : ''),
    )) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final owner = prefs.getString(cloudLocalOwnerKey);
    if (owner != null && owner != user) {
      throw const CloudFailure(
        'Os dados locais pertencem a outra Conta Miau. Entre nela e saia com backup antes de trocar de conta.',
      );
    }
    final payload = cloudPayload(widget.entries, prefs);
    final revision = await sendCloudBackup(
      cloud,
      prefs,
      user,
      payload,
      local: payload,
      remote: snapshot,
      allowNativeAdoption: true,
      expectedAccountRevision: accountRevision,
    );
    await recordCloudSync(prefs, user, revision, payload);
    await prefs.setString(cloudLocalOwnerKey, user);
    await prefs.setBool(cloudFirstBackupKey(user), true);
    await syncCredentialCompanion(cloud, user, prefs, force: true);
    if (mounted) {
      setState(() {
        message = 'Backup da biblioteca enviado.';
        credentialStatus =
            prefs.getString(cloudCredentialStatusKey(user)) ?? '';
      });
    }
  }

  Future<void> restore() async {
    final user = await cloud.requireAccount();
    final snapshot = await cloud.fetch(expectedUser: user);
    if (snapshot == null) {
      throw const CloudFailure('Ainda não há backup na nuvem.');
    }
    final entries = validateCloudPayload(snapshot.payload);
    final prefs = await SharedPreferences.getInstance();
    final owner = prefs.getString(cloudLocalOwnerKey);
    if (owner != null && owner != user) {
      throw const CloudFailure(
        'Os dados locais pertencem a outra Conta Miau. Entre nela e saia com backup antes de trocar de conta.',
      );
    }
    final original = cloudPayload(widget.entries, prefs);
    final originalDigest = cloudDigest(original);
    // Preferences absent from an older backup stay only when they already
    // belong to this account.
    final received = receiveCloudPayload(
      snapshot.payload,
      local: owner == user ? original : null,
    );
    if (!mounted) return;
    if (!await confirm(
      'Restaurar da nuvem?',
      '${entries.length} obras encontradas. A biblioteca, coleções, metas e medalhas atuais serão substituídas. As integrações são sincronizadas separadamente. Exporte um backup local antes, se necessário.',
    )) {
      return;
    }
    await cloud.requireAccount(expectedUser: user);
    if (cloudDigest(cloudPayload(widget.entries, prefs)) != originalDigest) {
      throw const CloudFailure(
        'A biblioteca mudou. Abra a restauração novamente.',
      );
    }
    if (!await widget.restore(entries)) {
      throw const CloudFailure('Não foi possível salvar a biblioteca.');
    }
    await restoreCloudExtras(received, prefs, replaceAll: owner != user);
    await recordCloudSync(prefs, user, snapshot.revision, received);
    await prefs.setString(cloudLocalOwnerKey, user);
    await prefs.setBool(cloudFirstBackupKey(user), true);
    await syncCredentialCompanion(cloud, user, prefs, force: true);
    if (mounted) {
      setState(() {
        message = 'Backup da biblioteca restaurado.';
        credentialStatus =
            prefs.getString(cloudCredentialStatusKey(user)) ?? '';
      });
    }
  }

  Future<void> resolveConflicts() async {
    final user = await cloud.requireAccount();
    final accountRevision = MiauCloud.localAccountRevision.value;
    final remote = await cloud.fetch(expectedUser: user);
    if (remote == null) throw const CloudFailure('Não há backup na nuvem.');
    final prefs = await SharedPreferences.getInstance();
    final owner = prefs.getString(cloudLocalOwnerKey);
    if (owner != null && owner != user) {
      throw const CloudFailure(
        'Os dados locais pertencem a outra Conta Miau. Entre nela e saia com backup antes de trocar de conta.',
      );
    }
    final local = cloudPayload(widget.entries, prefs);
    final plan = CloudMergePlan(
      local,
      remote.payload,
      base: await readCloudBase(prefs, user),
      baseRevision: prefs.getInt(cloudRevisionKey(user)),
      lastSent: await readCloudLastSent(prefs, user),
    );
    final conflicts = plan.conflicts;
    final remoteIds = <String>{};

    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Mesclar dispositivos'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Escolha a versão de cada registro em conflito. Exclusões são respeitadas quando existe uma base de sincronização comum.',
                  ),
                  if (widget.entries.any((e) => isNativeMiauyomiRecord(e.id)))
                    const Text(
                      'Obras locais do Miauyomi podem voltar ao backup, sem reativar vínculos anteriores.',
                    ),
                  for (final id in conflicts)
                    SwitchListTile(
                      title: Text(plan.label(id)),
                      subtitle: Text(
                        remoteIds.contains(id)
                            ? 'Versão da nuvem'
                            : 'Versão deste aparelho',
                      ),
                      value: remoteIds.contains(id),
                      onChanged: (value) => update(() {
                        if (value) {
                          remoteIds.add(id);
                        } else {
                          remoteIds.remove(id);
                        }
                      }),
                    ),
                ],
              ),
            ),
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Mesclar'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    if (cloudDigest(cloudPayload(widget.entries, prefs)) !=
        cloudDigest(local)) {
      throw const CloudFailure(
        'A biblioteca mudou. Abra a mesclagem novamente.',
      );
    }
    final merged = plan.resolve(remoteIds, remotePreferences: false);
    final revision = await sendCloudBackup(
      cloud,
      prefs,
      user,
      merged,
      local: local,
      remote: remote,
      allowNativeAdoption: true,
      expectedAccountRevision: accountRevision,
    );
    if (cloudDigest(cloudPayload(widget.entries, prefs)) !=
        cloudDigest(local)) {
      throw const CloudFailure(
        'A biblioteca mudou. A cópia mesclada está na nuvem; revise antes de restaurar.',
      );
    }
    if (!await widget.restore(validateCloudPayload(merged))) {
      throw const CloudFailure(
        'A cópia mesclada está na nuvem. Restaure para concluir.',
      );
    }
    await restoreCloudExtras(merged, prefs);
    await recordCloudSync(prefs, user, revision, merged);
    await prefs.setString(cloudLocalOwnerKey, user);
    await prefs.setBool(cloudFirstBackupKey(user), true);
    await syncCredentialCompanion(cloud, user, prefs, force: true);
    if (mounted) {
      setState(() {
        message = 'Bibliotecas mescladas.';
        credentialStatus =
            prefs.getString(cloudCredentialStatusKey(user)) ?? '';
      });
    }
  }

  Future<void> retryCredentialSync() async {
    final user = await cloud.requireAccount();
    final prefs = await SharedPreferences.getInstance();
    await syncCredentialCompanion(cloud, user, prefs, force: true);
    if (mounted) {
      setState(
        () => credentialStatus =
            prefs.getString(cloudCredentialStatusKey(user)) ?? '',
      );
    }
  }

  Future<void> resolveCredentialConflicts() async {
    final user = await cloud.requireAccount();
    final prefs = await SharedPreferences.getInstance();
    final backup = IntegrationCredentialBackup(cloud);
    final preview = await backup.preview(user, prefs);
    if (!mounted) return;
    if (preview == null) {
      if (!await confirm(
        'Proteger integrações?',
        'Não há backup das integrações na nuvem. Enviar somente as integrações deste aparelho?',
      )) {
        return;
      }
      await backup.sync(
        user,
        prefs,
        choice: CredentialBackupChoice.local,
        expectedAbsent: true,
      );
    } else if (preview.groups.isNotEmpty) {
      final choices = <String, CredentialBackupChoice>{};
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            title: const Text('Revisar integrações'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Escolha de onde manter cada integração diferente. Nenhuma chave ou token será mostrado.',
                  ),
                  for (final group in preview.groups)
                    ListTile(
                      title: Text(group),
                      subtitle: DropdownButton<CredentialBackupChoice>(
                        isExpanded: true,
                        value: choices[group],
                        hint: const Text('Escolha uma versão'),
                        items: const [
                          DropdownMenuItem(
                            value: CredentialBackupChoice.local,
                            child: Text('Deste aparelho'),
                          ),
                          DropdownMenuItem(
                            value: CredentialBackupChoice.remote,
                            child: Text('Da nuvem'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            update(() => choices[group] = value);
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
            actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: choices.length != preview.groups.length
                    ? null
                    : () => Navigator.pop(ctx, true),
                child: const Text('Salvar escolhas'),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
      await backup.sync(
        user,
        prefs,
        expectedPreview: preview,
        decisions: choices,
      );
    } else {
      await backup.sync(user, prefs);
    }
    await prefs.remove(cloudCredentialStatusKey(user));
    await prefs.remove(cloudCredentialConflictKey(user));
    await clearCloudRetry(prefs, user, credentials: true);
    if (mounted) {
      setState(() {
        message = 'Integrações sincronizadas.';
        credentialStatus = '';
      });
    }
  }

  Future<void> deleteAccount() async {
    final user = await cloud.requireAccount();
    if (!mounted) return;
    final password = TextEditingController();
    final phrase = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir Conta Miau'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'A exclusão é permanente e remove a conta e os backups de TODOS os aplicativos Miau. Os dados locais permanecem neste aparelho. Para confirmar, digite EXCLUIR CONTA MIAU e sua senha.',
              ),
              TextField(
                controller: phrase,
                decoration: const InputDecoration(labelText: 'Confirmação'),
              ),
              TextField(
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Senha'),
              ),
            ],
          ),
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              ctx,
              phrase.text == 'EXCLUIR CONTA MIAU' && password.text.isNotEmpty,
            ),
            child: const Text('Excluir permanentemente'),
          ),
        ],
      ),
    );
    final secret = password.text;
    password.dispose();
    phrase.dispose();
    if (accepted != true || !mounted) return;
    await cloud.deleteAccount(secret, expectedUser: user);
    await cloud.secure.delete(
      key: IntegrationCredentialBackup.baselineKey(user),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(cloudAutoKey, false);
    await forgetCloudSync(prefs, user);
    await prefs.setBool(cloudFirstBackupKey(user), true);
    if (mounted) {
      setState(() {
        automatic = false;
        message = 'Conta Miau excluída. Os dados locais foram preservados.';
      });
    }
  }

  Future<void> remove() async {
    final user = await cloud.requireAccount();
    final accountRevision = MiauCloud.localAccountRevision.value;
    final snapshot = await cloud.fetch(expectedUser: user);
    if (snapshot == null) throw const CloudFailure('Não há backup na nuvem.');
    if (!mounted) return;
    if (!await confirm(
      'Excluir backup da nuvem?',
      'A cópia do Miauboxd e o backup das integrações serão apagados da sua conta. Os dados deste aparelho e dos demais aplicativos Miau não serão excluídos.',
    )) {
      return;
    }
    if (accountRevision != MiauCloud.localAccountRevision.value) {
      throw const CloudFailure('A Conta Miau mudou.');
    }
    await cloud.delete(
      snapshot.revision,
      expectedUser: user,
      protectedNativeRows: validateCloudPayload(snapshot.payload)
          .any((e) => isNativeMiauyomiRecord(e.id)),
    );
    await cloud.secure.delete(
      key: IntegrationCredentialBackup.baselineKey(user),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(cloudAutoKey, false);
    await forgetCloudSync(prefs, user);
    if (mounted) setState(() => automatic = false);
    if (mounted) setState(() => message = 'Backup da nuvem excluído.');
  }

  @override
  Widget build(BuildContext context) => !webAccountEnabled
      ? const Card(
          child: ListTile(
            leading: Icon(Icons.cloud_off_outlined),
            title: Text('Conta Miau e nuvem'),
            subtitle: Text(
              'A versão web está em prévia. Login e backup serão liberados após a validação de segurança. Você pode usar a biblioteca local normalmente.',
            ),
          ),
        )
      : Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.cloud_outlined),
                title: const Text('Conta Miau e nuvem'),
                subtitle: Text(
                  !sessionReady
                      ? 'Verificando conta…'
                      : cloud.userId != null
                      ? 'Conectado · ${cloud.email ?? "Conta Miau"}'
                      : 'Opcional · o aplicativo funciona offline',
                ),
              ),
              if (busy) const LinearProgressIndicator(),
              if (sessionReady &&
                  cloud.canReconnectOAuth &&
                  MiauAuthDialog.centralAvailable(cloud))
                ListTile(
                  leading: const Icon(Icons.link_rounded),
                  title: const Text('Reconectar Conta Miau'),
                  subtitle: const Text(
                    'Atualize seu acesso sem sair da conta nem apagar a biblioteca.',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: busy ? null : () => run(reconnectAccount),
                ),
              if (!sessionReady) ...[
                if (message.isEmpty)
                  const LinearProgressIndicator()
                else
                  ListTile(
                    title: const Text('Tentar verificar conta novamente'),
                    onTap: loadSession,
                  ),
              ] else if (cloud.userId == null) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (MiauAuthDialog.centralAvailable(cloud)) ...[
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .primaryContainer,
                            foregroundColor: Theme.of(context)
                                .colorScheme
                                .onPrimaryContainer,
                            minimumSize: const Size.fromHeight(56),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                            textStyle: Theme.of(context).textTheme.titleMedium,
                          ),
                          onPressed: busy
                              ? null
                              : () =>
                                    run(() => login(false, centralOnly: true)),
                          icon: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            alignment: Alignment.center,
                            child: const GoogleMark(size: 24),
                          ),
                          label: const Text('Continuar com Google'),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Use sua Conta Miau em todos os nossos apps.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () => run(() => login(false)),
                          icon: const Icon(Icons.mail_outline_rounded),
                          label: const Text('Entrar ou criar conta com e-mail'),
                        ),
                      ] else ...[
                        FilledButton.icon(
                          onPressed: busy ? null : () => run(() => login(true)),
                          icon: const Icon(Icons.person_add_alt_1_rounded),
                          label: const Text('Criar Conta Miau'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () => run(() => login(false)),
                          icon: const Icon(Icons.login_rounded),
                          label: const Text('Já tenho uma conta'),
                        ),
                      ],
                    ],
                  ),
                ),
              ] else if (!widget.accountOnly) ...[
                SwitchListTile(
                  title: const Text('Sincronização automática'),
                  subtitle: Text(
                    autoStatus.isEmpty
                        ? 'Sincroniza ao abrir o app ou salvar alterações, sem sobrescrever conflitos.'
                        : autoStatus,
                  ),
                  value: automatic,
                  onChanged: busy
                      ? null
                      : (value) async {
                          await run(() async {
                            final prefs = await SharedPreferences.getInstance();
                            if (value &&
                                widget.entries.any(
                                  (e) => isNativeMiauyomiRecord(e.id),
                                )) {
                              final user = await cloud.requireAccount();
                              final generation =
                                  MiauCloud.localAccountRevision.value;
                              if (prefs.getString(cloudLocalOwnerKey) == user &&
                                  prefs.getInt(cloudRevisionKey(user)) ==
                                      null) {
                                final remote = await cloud.fetch(
                                  expectedUser: user,
                                );
                                if (!mounted ||
                                    generation !=
                                        MiauCloud.localAccountRevision.value) {
                                  return;
                                }
                                if (remote == null) {
                                  if (!await confirm(
                                    'Recriar backup da nuvem?',
                                    'As obras, os anexos e o histórico deste aparelho ficam como estão. O backup volta a existir, mas vínculos antigos do Miauyomi não serão retomados sem nova autorização.',
                                  )) {
                                    return;
                                  }
                                  await cloud.requireAccount(
                                    expectedUser: user,
                                  );
                                  if (!mounted ||
                                      generation !=
                                          MiauCloud
                                              .localAccountRevision
                                              .value) {
                                    return;
                                  }
                                  final fence = cloud.nativeSessionFence(user);
                                  if (fence == null ||
                                      !await prefs.setBool(
                                        cloudFirstPendingKey(user),
                                        true,
                                      ) ||
                                      !await prefs.setString(
                                        nativeRestartKey(user),
                                        fence,
                                      )) {
                                    throw const CloudFailure(
                                      'Não foi possível salvar a autorização de novo backup.',
                                    );
                                  }
                                }
                              }
                            } else if (!value && cloud.userId != null) {
                              await prefs.remove(
                                nativeRestartKey(cloud.userId!),
                              );
                            }
                            if (!await prefs.setBool(cloudAutoKey, value)) {
                              throw const CloudFailure(
                                'Não foi possível salvar a preferência.',
                              );
                            }
                            if (mounted) setState(() => automatic = value);
                          });
                          if (mounted && value && automatic) await syncNow();
                        },
                ),
                if (widget.onSyncNow != null)
                  ListTile(
                    leading: const Icon(Icons.sync_rounded),
                    title: const Text('Sincronizar agora'),
                    subtitle: const Text(
                      'Envia ou recebe alterações seguras da Conta Miau.',
                    ),
                    onTap: busy ? null : syncNow,
                  ),
                ListTile(
                  leading: const Icon(Icons.cloud_upload_outlined),
                  title: const Text('Enviar backup'),
                  onTap: busy ? null : () => run(upload),
                ),
                ListTile(
                  leading: const Icon(Icons.cloud_download_outlined),
                  title: const Text('Restaurar backup'),
                  onTap: busy ? null : () => run(restore),
                ),
                ListTile(
                  leading: const Icon(Icons.merge_type),
                  title: const Text('Mesclar dispositivos'),
                  onTap: busy ? null : () => run(resolveConflicts),
                ),
                if (credentialStatus.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.key_outlined),
                    title: const Text('Integrações'),
                    subtitle: Text(credentialStatus),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: busy
                        ? null
                        : () => run(
                            credentialStatus.startsWith(
                                  'Integrações diferentes',
                                )
                                ? resolveCredentialConflicts
                                : retryCredentialSync,
                          ),
                  ),
                ListTile(
                  title: const Text('Excluir backup da nuvem'),
                  onTap: busy ? null : () => run(remove),
                ),
                ListTile(
                  leading: const Icon(Icons.person_remove_outlined),
                  title: const Text('Excluir Conta Miau'),
                  onTap: busy ? null : () => run(deleteAccount),
                ),
                if (widget.resetLocal != null)
                  ListTile(
                    leading: const Icon(Icons.logout_rounded),
                    title: const Text('Sair da Conta Miau'),
                    subtitle: const Text(
                      'Salvar backup e limpar este aparelho',
                    ),
                    onTap: busy ? null : () => run(signOutAndReset),
                  ),
              ],
              if (sessionReady && cloud.userId != null)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.cloud_upload_outlined),
                  title: const Text('Proteger dados deste aparelho'),
                  subtitle: const Text(
                    'Primeiro backup, sem sobrescrever a nuvem.',
                  ),
                  onTap: busy ? null : () => run(firstBackup),
                ),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'A nuvem guarda uma cópia dos seus dados pessoais de mídia. Inclui chaves de API e autorizações de integrações em backup separado, privado da conta. Não envia sua senha da Conta Miau. Ao sair, os dados pessoais locais são limpos somente após confirmar o backup.',
                ),
              ),
              if (message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(message),
                ),
            ],
          ),
        );
}
