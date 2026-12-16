// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'social_profiles.dart';
import 'social_avatar.dart';
import 'social_connections_page.dart';
import 'social_remote_library.dart';

class SocialProfilePage extends StatefulWidget {
  const SocialProfilePage({super.key, this.onOpen});
  final SocialOpenWork? onOpen;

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
  int _avatar = 0;
  bool _private = true;
  bool _discoverable = false;
  bool _shareActivity = false;
  bool _shareReviews = false;
  bool _shareProgress = false;
  bool _shareLibrary = false;
  String? _savedUsername;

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
    _savedUsername = profile?.username;
    _avatar = profile?.avatar ?? 0;
    _private = profile?.isPrivate ?? true;
    _discoverable = profile?.discoverable ?? false;
    _shareActivity = profile?.shareActivity ?? false;
    _shareReviews = profile?.shareReviews ?? false;
    _shareProgress = profile?.shareProgress ?? false;
    _shareLibrary = profile?.shareLibrary ?? false;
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
          avatar: _avatar,
          isPrivate: _private,
          discoverable: _discoverable,
          shareActivity: _shareActivity,
          shareReviews: _shareReviews,
          shareProgress: _shareProgress,
          shareLibrary: _shareLibrary,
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
        SnackBar(content: Text(remove ? 'Perfil removido.' : 'Perfil salvo.')),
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
          'O perfil online é opcional e privado por padrão. Seu perfil local '
          'e sua biblioteca só serão compartilhados se você autorizar. '
          'Publique a biblioteca pela aba Perfil após salvar as preferências.',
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
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < socialAvatarColors.length; i++)
                ChoiceChip(
                  avatar: SocialAvatar(index: i, radius: 16),
                  label: Text('${i + 1}'),
                  selected: _avatar == i,
                  onSelected: _busy ? null : (_) => setState(() => _avatar = i),
                ),
            ],
          ),
          const SizedBox(height: 12),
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
          if (_exists) ...[
            SwitchListTile(
              title: const Text('Perfil privado'),
              subtitle: const Text('Aprovar solicitações de seguidores'),
              value: _private,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _private = value),
            ),
            SwitchListTile(
              title: const Text('Permitir busca pelo username'),
              subtitle: const Text('Exibe nome, avatar e biografia na busca'),
              value: !_private || _discoverable,
              onChanged: _busy || !_private
                  ? null
                  : (value) => setState(() => _discoverable = value),
            ),
            const Divider(),
            const Text('Compartilhamento'),
            const Text(
              'Estas preferências são salvas agora. A biblioteca e as atividades '
              'dependem da sincronização e da sua autorização.',
            ),
            SwitchListTile(
              title: const Text('Biblioteca'),
              subtitle: const Text('Permite mostrar obras, status e favoritos'),
              value: _shareLibrary,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _shareLibrary = value),
            ),
            SwitchListTile(
              title: const Text('Progresso'),
              subtitle: const Text(
                'Episódios assistidos e progresso das obras',
              ),
              value: _shareProgress,
              onChanged: _busy || !_shareLibrary
                  ? null
                  : (value) => setState(() => _shareProgress = value),
            ),
            SwitchListTile(
              title: const Text('Avaliações e comentários'),
              subtitle: const Text('Notas, resenhas e emoções registradas'),
              value: _shareReviews,
              onChanged: _busy || !_shareLibrary
                  ? null
                  : (value) => setState(() => _shareReviews = value),
            ),
            SwitchListTile(
              title: const Text('Atividades'),
              subtitle: const Text(
                'Novas atividades no feed; sem publicar histórico',
              ),
              value: _shareActivity,
              onChanged: _busy || !_shareLibrary
                  ? null
                  : (value) => setState(() => _shareActivity = value),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : () => _change(),
            child: Text(_exists ? 'Salvar perfil' : 'Criar perfil privado'),
          ),
          if (_exists && _savedUsername != null) ...[
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () async {
                      await Clipboard.setData(
                        ClipboardData(text: '@$_savedUsername'),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Username copiado.')),
                      );
                    },
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Copiar username'),
            ),
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () => SharePlus.instance.share(
                      ShareParams(text: 'Miauboxd: @$_savedUsername'),
                    ),
              icon: const Icon(Icons.share_rounded),
              label: const Text('Compartilhar perfil'),
            ),
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => SocialConnectionsPage(
                          expectedUser: _user!,
                          onOpen: widget.onOpen,
                        ),
                      ),
                    ),
              icon: const Icon(Icons.people_outline_rounded),
              label: const Text('Amigos e solicitações'),
            ),
          ],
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
