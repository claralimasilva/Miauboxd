import 'app_failure.dart';
import 'dart:convert';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'library.dart';
import 'cloud_backup.dart';

class CloudBackupPanel extends StatefulWidget {
  const CloudBackupPanel({
    super.key,
    required this.entries,
    required this.restore,
    this.accountOnly = false,
  });
  final bool accountOnly;
  final List<MediaEntry> entries;
  final Future<bool> Function(List<MediaEntry>) restore;
  @override
  State<CloudBackupPanel> createState() => _CloudBackupPanelState();
}

class _CloudBackupPanelState extends State<CloudBackupPanel> {
  final client = http.Client();
  late final cloud = MiauCloud(client);
  bool busy = false;
  bool sessionReady = false;
  bool automatic = false;
  String autoStatus = '';
  String message = '';
  @override
  void initState() {
    super.initState();
    loadSession();
  }

  Future<void> loadSession() async {
    // Reading the persisted session must not be skipped while a backup is running.
    if (mounted) {
      setState(() {
        sessionReady = false;
        message = '';
      });
    }
    try {
      await cloud.readSession();
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          automatic = prefs.getBool(cloudAutoKey) ?? false;
          autoStatus = prefs.getString(cloudStatusKey) ?? '';
          sessionReady = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              message = 'Não foi possível verificar a conta. Tente novamente.',
        );
      }
    }
  }

  @override
  void dispose() {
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
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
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
  Future<void> login(bool create) async {
    if (cloud.userId != null) {
      if (mounted) {
        setState(() => message = 'Você já está conectada à Conta Miau.');
      }
      return;
    }
    final email = TextEditingController(), password = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(create ? 'Criar conta Miau' : 'Entrar na conta Miau'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'E-mail'),
            ),
            TextField(
              controller: password,
              obscureText: true,
              autofillHints: [
                create ? AutofillHints.newPassword : AutofillHints.password,
              ],
              decoration: const InputDecoration(
                labelText: 'Senha (mínimo 8 caracteres)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continuar'),
          ),
        ],
      ),
    );
    final address = email.text.trim(), secret = password.text;
    email.dispose();
    password.dispose();
    if (ok != true) return;
    if (!address.contains('@') || secret.length < 8) {
      throw const CloudFailure(
        'Informe um e-mail válido e senha de pelo menos 8 caracteres.',
      );
    }
    if (create) {
      final signed = await cloud.signUp(address, secret);
      if (!signed && mounted) {
        setState(
          () => message = 'Confirme o e-mail recebido e depois entre na conta.',
        );
      }
    } else {
      await cloud.signIn(address, secret);
      if (mounted) setState(() => message = 'Conta Miau conectada.');
    }
  }

  Future<void> upload() async {
    final user = await cloud.requireAccount();
    final snapshot = await cloud.fetch(expectedUser: user);
    if (!mounted) return;
    if (!await confirm(
      'Enviar backup?',
      snapshot == null
          ? 'Uma cópia da biblioteca, metas, coleções e medalhas será guardada na sua conta.'
          : 'A cópia atual da nuvem será substituída pela biblioteca deste aparelho. Nenhuma credencial de API será enviada.',
    )) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final payload = cloudPayload(widget.entries, prefs);
    final revision = await cloud.upload(
      payload,
      expectedRevision: snapshot?.revision,
      expectedUser: user,
    );
    await cloud.requireAccount(expectedUser: user);
    await recordCloudSync(prefs, user, revision, payload);
    if (mounted) setState(() => message = 'Backup enviado.');
  }

  Future<void> restore() async {
    final user = await cloud.requireAccount();
    final snapshot = await cloud.fetch(expectedUser: user);
    if (snapshot == null) {
      throw const CloudFailure('Ainda não há backup na nuvem.');
    }
    final entries = validateCloudPayload(snapshot.payload);
    final prefs = await SharedPreferences.getInstance();
    final originalDigest = cloudDigest(cloudPayload(widget.entries, prefs));
    if (!mounted) return;
    if (!await confirm(
      'Restaurar da nuvem?',
      '${entries.length} obras encontradas. A biblioteca, coleções, metas e medalhas atuais serão substituídas. Exporte um backup local antes, se necessário.',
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
    await restoreCloudExtras(
      snapshot.payload,
      await SharedPreferences.getInstance(),
    );
    await recordCloudSync(prefs, user, snapshot.revision, snapshot.payload);
    if (mounted) setState(() => message = 'Backup restaurado.');
  }

  Future<void> resolveConflicts() async {
    final user = await cloud.requireAccount();
    final remote = await cloud.fetch(expectedUser: user);
    if (remote == null) throw const CloudFailure('Não há backup na nuvem.');
    final prefs = await SharedPreferences.getInstance();
    final local = cloudPayload(widget.entries, prefs);
    final savedBase = prefs.getString(cloudBaseKey(user));
    final plan = CloudMergePlan(
      local,
      remote.payload,
      base: savedBase == null
          ? null
          : jsonDecode(savedBase) as Map<String, dynamic>,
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
    final revision = await cloud.upload(
      merged,
      expectedRevision: remote.revision,
      expectedUser: user,
    );
    await cloud.requireAccount(expectedUser: user);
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
    if (mounted) setState(() => message = 'Bibliotecas mescladas.');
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(cloudAutoKey, false);
    await prefs.remove(cloudRevisionKey(user));
    await prefs.remove(cloudDigestKey(user));
    await prefs.remove(cloudBaseKey(user));
    if (mounted) {
      setState(() {
        automatic = false;
        message = 'Conta Miau excluída. Os dados locais foram preservados.';
      });
    }
  }

  Future<void> remove() async {
    final user = await cloud.requireAccount();
    final snapshot = await cloud.fetch(expectedUser: user);
    if (snapshot == null) throw const CloudFailure('Não há backup na nuvem.');
    if (!mounted) return;
    if (!await confirm(
      'Excluir backup da nuvem?',
      'A cópia do Miauboxd será apagada da sua conta. Os dados deste aparelho e dos demais aplicativos Miau não serão excluídos.',
    )) {
      return;
    }
    await cloud.delete(snapshot.revision, expectedUser: user);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(cloudAutoKey, false);
    await prefs.remove(cloudRevisionKey(user));
    await prefs.remove(cloudDigestKey(user));
    await prefs.remove(cloudBaseKey(user));
    if (mounted) setState(() => automatic = false);
    if (mounted) setState(() => message = 'Backup da nuvem excluído.');
  }

  @override
  Widget build(BuildContext context) => Card(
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
        if (!sessionReady) ...[
          if (message.isEmpty)
            const LinearProgressIndicator()
          else
            ListTile(
              title: const Text('Tentar verificar conta novamente'),
              onTap: loadSession,
            ),
        ] else if (cloud.userId == null) ...[
          ListTile(
            title: const Text('Entrar'),
            onTap: busy ? null : () => run(() => login(false)),
          ),
          ListTile(
            title: const Text('Criar conta'),
            onTap: busy ? null : () => run(() => login(true)),
          ),
        ] else if (!widget.accountOnly) ...[
          SwitchListTile(
            title: const Text('Backup automático'),
            subtitle: Text(
              autoStatus.isEmpty
                  ? 'Ao abrir o app ou salvar alterações; requer primeiro backup manual.'
                  : autoStatus,
            ),
            value: automatic,
            onChanged: busy
                ? null
                : (value) => run(() async {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setBool(cloudAutoKey, value);
                    if (mounted) setState(() => automatic = value);
                  }),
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
          ListTile(
            title: const Text('Excluir backup da nuvem'),
            onTap: busy ? null : () => run(remove),
          ),
          ListTile(
            leading: const Icon(Icons.person_remove_outlined),
            title: const Text('Excluir Conta Miau'),
            onTap: busy ? null : () => run(deleteAccount),
          ),
          ListTile(
            title: const Text('Sair neste aparelho'),
            onTap: busy
                ? null
                : () => run(() async {
                    await cloud.signOut();
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setBool(cloudAutoKey, false);
                    if (mounted) setState(() => automatic = false);
                  }),
          ),
        ],
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text(
            'A nuvem guarda uma cópia dos seus dados pessoais de mídia. Não envia senhas de outras plataformas nem chaves de API. Os dados locais permanecem ao sair.',
          ),
        ),
        if (message.isNotEmpty)
          Padding(padding: const EdgeInsets.all(12), child: Text(message)),
      ],
    ),
  );
}
