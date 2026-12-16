import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'social_profiles.dart';

class SocialProfilePage extends StatefulWidget {
  const SocialProfilePage({super.key});

  @override
  State<SocialProfilePage> createState() => _SocialProfilePageState();
}

class _SocialProfilePageState extends State<SocialProfilePage> {
  final _client = http.Client();
  late final _cloud = MiauCloud(_client);
  late final _profiles = SocialProfiles(_cloud);
  final _username = TextEditingController();
  final _name = TextEditingController();
  final _bio = TextEditingController();
  String? _user;
  String? _error;
  bool _busy = true;
  bool _exists = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _client.close();
    _username.dispose();
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  void _setProfile(SocialProfileDraft? profile) {
    _exists = profile != null;
    _username.text = profile?.username ?? '';
    _name.text = profile?.displayName ?? '';
    _bio.text = profile?.biography ?? '';
  }

  String _message(Object error) =>
      error is CloudFailure ? error.message : AppFailure.describe(error);

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
      _user = null;
      _setProfile(null);
    });
    try {
      await _cloud.readSession();
      final user = _cloud.userId;
      if (user == null) return;
      final profile = await _profiles.read(expectedUser: user);
      if (!mounted) return;
      setState(() {
        _user = user;
        _setProfile(profile);
      });
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _change({bool remove = false}) async {
    final user = _user;
    if (user == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      SocialProfileDraft? saved;
      if (remove) {
        await _profiles.remove(expectedUser: user);
      } else {
        final draft = SocialProfileDraft(
          username: _username.text,
          displayName: _name.text,
          biography: _bio.text,
        );
        saved = await _profiles.save(
          draft,
          expectedUser: user,
          create: !_exists,
        );
      }
      if (!mounted) return;
      setState(() => _setProfile(saved));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(remove ? 'Perfil removido.' : 'Perfil salvo.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      // Never leave another account's profile editable after a session change.
      try {
        await _cloud.requireAccount(expectedUser: user);
      } catch (_) {
        if (mounted) {
          setState(() {
            _user = null;
            _setProfile(null);
          });
        }
      }
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmRemoval() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir perfil online?'),
        content: const Text(
          'Sua Conta Miau, biblioteca local e backups serão preservados.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await _change(remove: true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Perfil online')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'O perfil online é opcional e privado. Seu perfil local e sua '
          'biblioteca não serão publicados.',
        ),
        const SizedBox(height: 16),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (_user == null && !_busy) ...[
          if (_error == null)
            const Text('Entre na Conta Miau em Ajustes → Conta e backup.'),
          OutlinedButton(
            onPressed: _load,
            child: const Text('Tentar novamente'),
          ),
        ],
        if (_user != null) ...[
          TextField(
            controller: _username,
            enabled: !_busy,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Nome de usuário'),
            maxLength: 24,
          ),
          TextField(
            controller: _name,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Nome de exibição'),
            maxLength: 60,
          ),
          TextField(
            controller: _bio,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Biografia'),
            maxLength: 280,
            maxLines: 3,
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : () => _change(),
            child: Text(_exists ? 'Salvar perfil' : 'Criar perfil privado'),
          ),
          if (_exists)
            TextButton(
              onPressed: _busy ? null : _confirmRemoval,
              child: const Text('Excluir perfil online'),
            ),
          OutlinedButton(
            onPressed: _busy ? null : _load,
            child: const Text('Atualizar perfil'),
          ),
        ],
      ],
    ),
  );
}
