// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'kosync_connection.dart';
import 'miau_spacing.dart';

class KoSyncSettingsTile extends StatelessWidget {
  const KoSyncSettingsTile({super.key, required this.scope});
  final String scope;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.sync_rounded),
    title: const Text('KOSync'),
    subtitle: const Text('Servidor de progresso do KOReader e do Readest'),
    onTap: () {
      showDialog<void>(
        context: context,
        builder: (_) => _KoSyncSettingsDialog(scope: scope),
      );
    },
  );
}

class _KoSyncSettingsDialog extends StatefulWidget {
  const _KoSyncSettingsDialog({required this.scope});
  final String scope;

  @override
  State<_KoSyncSettingsDialog> createState() => _KoSyncSettingsDialogState();
}

class _KoSyncSettingsDialogState extends State<_KoSyncSettingsDialog> {
  late final _settings = KoSyncLocalSettings(widget.scope);
  final _server = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  KoSyncCredentials? _saved;
  bool _busy = true;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final config = await _settings.read();
      if (!mounted) return;
      _saved = config;
      _server.text = config?.server.toString() ?? '';
      _user.text = config?.user ?? '';
      setState(() => _busy = false);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _message = 'Não foi possível ler os ajustes neste aparelho.';
        });
      }
    }
  }

  Future<void> _testAndSave() async {
    final server = normalizeKoSyncServer(_server.text);
    final user = _user.text.trim();
    if (server == null || user.isEmpty) {
      setState(
        () => _message = 'Informe o endereço HTTPS do servidor e o usuário.',
      );
      return;
    }
    final previous = _saved;
    final config = _password.text.isNotEmpty
        ? KoSyncCredentials.fromPassword(server, user, _password.text)
        : previous?.server == server && previous?.user == user
        ? previous
        : null;
    if (config == null) {
      setState(() => _message = 'Informe a senha KOSync desse servidor.');
      return;
    }
    setState(() {
      _message = null;
      _busy = true;
    });
    final client = http.Client();
    try {
      final result = await KoSyncConnection(client).test(config);
      if (!mounted) return;
      if (result == KoSyncConnectionResult.ok) {
        final next = await _settings.saveVerified(previous, config);
        if (!mounted) return;
        if (next == null) {
          setState(() => _message = 'A conexão mudou. Reabra os ajustes.');
          return;
        }
        _saved = next;
        _password.clear();
      }
      setState(
        () => _message = switch (result) {
          KoSyncConnectionResult.ok =>
            'O servidor aceitou a conexão. Ajustes salvos neste aparelho.',
          KoSyncConnectionResult.invalidCredentials =>
            'O servidor recusou o usuário ou a senha.',
          KoSyncConnectionResult.incompatible => 'Endereço incorreto ou servidor incompatível. Use o endereço HTTPS final, sem redirecionamento.',
          KoSyncConnectionResult.unavailable => 'Não foi possível alcançar o servidor. Na web, ele precisa aceitar conexões do Miauboxd (CORS).',
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Não foi possível salvar os ajustes.');
      }
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setAutomatic(bool enabled, {bool send = false}) async {
    final captured = _saved;
    if (captured == null || _busy) return;
    setState(() => _busy = true);
    try {
      final updated = send
          ? await _settings.setAutoSend(captured, enabled)
          : await _settings.setAutoResume(captured, enabled);
      if (!mounted) return;
      setState(() {
        _saved = updated ?? _saved;
        _message = updated == null
            ? 'A conexão mudou. Reabra os ajustes.'
            : null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Não foi possível salvar o ajuste.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    setState(() => _busy = true);
    try {
      await _settings.remove();
      if (!mounted) return;
      _server.clear();
      _user.clear();
      _password.clear();
      setState(() {
        _saved = null;
        _message =
            'Conexão removida deste aparelho. Nada foi apagado do servidor.';
      });
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Não foi possível remover a conexão.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _server.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Conexão KOSync'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Use o mesmo servidor e login do seu leitor. Ao abrir um EPUB, o app consulta a posição. O livro não é enviado.',
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _server,
            enabled: !_busy,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Servidor HTTPS'),
          ),
          TextField(
            controller: _user,
            enabled: !_busy,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Usuário'),
          ),
          TextField(
            controller: _password,
            enabled: !_busy,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: _saved == null
                  ? 'Senha KOSync'
                  : 'Senha (deixe vazia para manter)',
            ),
          ),
          const SizedBox(height: 8),
          if (_busy) const LinearProgressIndicator(),
          if (_message != null) Text(_message!),
          if (_saved != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Retomar leitura pelo KOSync'),
              subtitle: const Text(
                'Busca a posição confirmada ao abrir um EPUB no Android.',
              ),
              value: _saved?.autoResumeToken != null,
              onChanged: _busy ? null : _setAutomatic,
            ),
          if (_saved?.autoResumeToken != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Enviar posição ao fechar'),
              subtitle: const Text(
                'Confere o servidor antes de enviar. Gravações simultâneas '
                'em dois aparelhos ainda podem se sobrepor.',
              ),
              value: _saved!.sendOnClose,
              onChanged: _busy
                  ? null
                  : (enabled) => _setAutomatic(enabled, send: true),
            ),
          if (_saved != null)
            TextButton(
              onPressed: _busy ? null : _remove,
              child: const Text('Remover conexão salva'),
            ),
        ],
      ),
    ),
    actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Fechar'),
      ),
      FilledButton(
        onPressed: _busy ? null : _testAndSave,
        child: const Text('Testar e salvar'),
      ),
    ],
  );
}
