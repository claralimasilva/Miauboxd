import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'miau_spacing.dart';
import 'social_profiles.dart';
import 'social_profile_link.dart';
import 'social_avatar.dart';
import 'social_profile_photo.dart';
import 'profile_photo_crop_dialog.dart';
import 'social_connections_page.dart';
import 'social_remote_library.dart';
import 'social_library.dart';

class SocialProfilePage extends StatefulWidget {
  const SocialProfilePage({
    super.key,
    this.onOpen,
    this.privacyOnly = false,
    this.onSocialChanged,
    this.onSyncLibrary,
    this.clientFactory,
  });
  final http.Client Function()? clientFactory;
  final Future<bool> Function(String expectedUser)? onSyncLibrary;
  final bool privacyOnly;
  final VoidCallback? onSocialChanged;
  final SocialOpenWork? onOpen;

  @override
  State<SocialProfilePage> createState() => _SocialProfilePageState();
}

class _SocialProfilePageState extends State<SocialProfilePage> {
  late final _client = widget.clientFactory?.call() ?? http.Client();
  late final _cloud = MiauCloud(_client);
  late final _profiles = SocialProfiles(_cloud);
  final _username = TextEditingController();
  final _name = TextEditingController();
  final _bio = TextEditingController();
  String? _user;
  String? _error;
  bool _busy = true;
  bool _exists = false;
  SocialProfileDraft? _original;
  int _avatar = 0;
  String? _photoPng;
  bool _photoChanged = false;
  bool _choosingPhoto = false;
  bool _private = false;
  bool _discoverable = true;
  bool _shareActivity = true;
  bool _shareMilestones = false;
  bool _shareReviews = true;
  bool _shareProgress = true;
  bool _shareLibrary = true;
  bool? _autoSync;
  bool _showPrivacy = false;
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
    _original = profile;
    _exists = profile != null;
    _savedUsername = profile?.username;
    _avatar = profile?.avatar ?? 0;
    _photoPng = profile?.photoPng;
    _photoChanged = false;
    _private = profile?.isPrivate ?? false;
    _discoverable = profile?.discoverable ?? true;
    _shareActivity = profile?.shareActivity ?? true;
    _shareMilestones = profile?.shareMilestones ?? false;
    _shareReviews = profile?.shareReviews ?? true;
    _shareProgress = profile?.shareProgress ?? true;
    _shareLibrary = profile?.shareLibrary ?? true;
    _autoSync = profile == null ? true : profile.autoSync;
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

  Future<void> _syncLibrary() async {
    final user = _user;
    final sync = widget.onSyncLibrary;
    if (user == null ||
        sync == null ||
        _busy ||
        _original?.shareLibrary != true ||
        !_shareLibrary) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _cloud.requireAccount(expectedUser: user);
      final published = await sync(user);
      if (!mounted) return;
      if (!published) {
        setState(
          () => _error = 'Há uma versão social mais recente. Suas alterações locais foram preservadas.',
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choosePhoto() async {
    final user = _user;
    if (user == null || _busy || _choosingPhoto) return;
    setState(() => _choosingPhoto = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
        withData: kIsWeb,
      );
      if (result == null) return;
      final file = result.files.single;
      if (file.size <= 0 || file.size > profilePhotoMaxInput) {
        throw const FormatException('Escolha uma imagem de até 8 MB.');
      }
      final preview = await prepareProfilePhoto(await file.xFile.readAsBytes());
      late final String encoded;
      try {
        if (!mounted || _user != user) return;
        final crop = await showDialog<ProfilePhotoCrop>(
          context: context,
          builder: (_) => ProfilePhotoCropDialog(image: preview),
        );
        if (!mounted || _user != user || crop == null) return;
        encoded = await encodeCroppedProfilePhoto(preview, crop);
      } finally {
        preview.dispose();
      }
      await _cloud.requireAccount(expectedUser: user);
      if (!mounted || _user != user) return;
      setState(() {
        _photoPng = encoded;
        _photoChanged = true;
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Não foi possível preparar a foto. Escolha uma imagem válida de até 8 MB.',
        );
      }
    } finally {
      if (mounted) setState(() => _choosingPhoto = false);
    }
  }

  Future<void> _change({bool remove = false}) async {
    final user = _user;
    if (user == null || _busy || _choosingPhoto) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final original = _original;
      SocialProfileDraft? saved;
      final prefs = await SharedPreferences.getInstance();
      await _cloud.requireAccount(expectedUser: user);
      if (remove) {
        await _profiles.remove(expectedUser: user);
      } else {
        final draft = SocialProfileDraft(
          username: _username.text,
          displayName: _name.text,
          biography: _bio.text,
          avatar: _avatar,
          photoPng: _photoPng,
          isPrivate: _private,
          discoverable: _discoverable,
          shareActivity: _shareActivity,
          shareReviews: _shareReviews,
          shareProgress: _shareProgress,
          shareLibrary: _shareLibrary,
          // Never kept in reserve: going public again asks for it once more.
          shareMilestones:
              _shareMilestones && !_private && _shareLibrary && _shareActivity,
          autoSync: _autoSync,
        );
        saved = await _profiles.save(
          draft,
          expectedUser: user,
          create: !_exists,
          identityOnly: _exists && !widget.privacyOnly,
          privacyOnly: widget.privacyOnly,
          photoChanged: _photoChanged,
        );
      }
      await _cloud.requireAccount(expectedUser: user);
      final changed =
          original == null ||
          saved == null ||
          original.autoSync != saved.autoSync ||
          original.shareLibrary != saved.shareLibrary ||
          original.shareProgress != saved.shareProgress ||
          original.shareReviews != saved.shareReviews ||
          original.shareActivity != saved.shareActivity ||
          original.isPrivate != saved.isPrivate ||
          original.discoverable != saved.discoverable;
      await SocialLibrary.applyAutoConsent(
        prefs,
        user,
        saved,
        invalidate: changed,
        explicitDeviceConsent:
            saved?.autoSync == true &&
            (original == null || original.autoSync != true) &&
            !remove,
      );
      widget.onSocialChanged?.call();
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
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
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
    appBar: AppBar(
      title: Text(widget.privacyOnly ? 'Privacidade social' : 'Perfil online'),
      actions: [
        if (_user != null && (!widget.privacyOnly || _exists))
          PopupMenuButton<String>(
            tooltip: 'Opções do perfil',
            enabled: !_busy && !_choosingPhoto,
            onSelected: (action) {
              if (action == 'refresh') {
                _load();
              } else if (action == 'remove') {
                _confirmRemoval();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'refresh',
                child: Text('Atualizar perfil'),
              ),
              if (!widget.privacyOnly && _exists)
                PopupMenuItem(
                  value: 'remove',
                  child: Text(
                    'Excluir perfil online',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
      ],
    ),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            widget.privacyOnly
                ? 'Controle o que outras pessoas podem ver. O backup pessoal é independente.'
                : 'Seu perfil é opcional. Novos perfis e bibliotecas são públicos por padrão, com sincronização automática. Resenhas privadas continuam privadas.',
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
              const Text('Entre em Perfil → Ajustes → Conta Miau.'),
            OutlinedButton(
              onPressed: _load,
              child: const Text('Tentar novamente'),
            ),
          ],
          if (_user != null && widget.privacyOnly && !_exists && !_busy)
            const Text(
              'Crie seu perfil na aba Perfil antes de configurar a privacidade social.',
            ),
          if (_user != null && (!widget.privacyOnly || _exists)) ...[
            if (!widget.privacyOnly) ...[
              SocialAvatarSelector(
                index: _avatar,
                photoPng: _photoPng,
                onChanged: _busy || _choosingPhoto
                    ? null
                    : (index) => setState(() {
                        _avatar = index;
                        if (_photoPng != null) {
                          _photoPng = null;
                          _photoChanged = true;
                        }
                      }),
              ),
              OutlinedButton.icon(
                onPressed: _busy || _choosingPhoto ? null : _choosePhoto,
                icon: const Icon(Icons.add_a_photo_outlined),
                label: Text(
                  _choosingPhoto ? 'Preparando foto…' : 'Escolher foto',
                ),
              ),
              if (_photoPng != null)
                const SizedBox(height: MiauSpacing.buttonGap),
              if (_photoPng != null)
                TextButton(
                  onPressed: _busy || _choosingPhoto
                      ? null
                      : () => setState(() {
                          _photoPng = null;
                          _photoChanged = true;
                        }),
                  child: const Text('Usar avatar Miau'),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _username,
                enabled: !_busy,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Nome de usuário'),
                maxLength: 24,
              ),
              if (_exists && _savedUsername != null)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: MiauSpacing.buttonGap,
                  runSpacing: MiauSpacing.buttonGap,
                  children: [
                    Text('@$_savedUsername'),
                    IconButton(
                      tooltip: 'Copiar username',
                      onPressed: _busy
                          ? null
                          : () async {
                              await Clipboard.setData(
                                ClipboardData(text: '@$_savedUsername'),
                              );
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Username copiado.'),
                                ),
                              );
                            },
                      icon: const Icon(Icons.copy_rounded),
                    ),
                    IconButton(
                      tooltip: 'Compartilhar perfil',
                      onPressed: _busy
                          ? null
                          : () => SharePlus.instance.share(
                              ShareParams(
                                text: profileInvitation(_savedUsername!),
                              ),
                            ),
                      icon: const Icon(Icons.share_rounded),
                    ),
                  ],
                ),
              TextField(
                controller: _name,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Nome de exibição',
                ),
                maxLength: 60,
              ),
              TextField(
                controller: _bio,
                enabled: !_busy,
                decoration: const InputDecoration(labelText: 'Biografia'),
                maxLength: 280,
                maxLines: 3,
              ),
            ],
            if (!widget.privacyOnly && !_exists)
              TextButton(
                onPressed: () => setState(() => _showPrivacy = !_showPrivacy),
                child: Text(
                  _showPrivacy
                      ? 'Ocultar opções de privacidade'
                      : 'Alterar privacidade antes de criar',
                ),
              ),
            if (widget.privacyOnly || (!_exists && _showPrivacy)) ...[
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
                subtitle: const Text(
                  'Permite mostrar obras, status e favoritos',
                ),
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
              SwitchListTile(
                title: const Text('Mostrar na Comunidade'),
                subtitle: Text(
                  _private
                      ? 'Disponível só para perfil público'
                      : 'Qualquer Conta Miau vê quando você começa ou conclui '
                            'séries, animes e jogos, assiste a filmes e lê '
                            'livros. Episódios não aparecem.',
                ),
                value:
                    _shareMilestones &&
                    !_private &&
                    _shareLibrary &&
                    _shareActivity,
                onChanged:
                    _busy || _private || !_shareLibrary || !_shareActivity
                    ? null
                    : (value) => setState(() => _shareMilestones = value),
              ),
              SwitchListTile(
                title: const Text('Sincronização social automática'),
                subtitle: Text(
                  _autoSync == null
                      ? 'Conta antiga: ative se quiser sincronizar automaticamente em todos os dispositivos.'
                      : 'Envia alterações quando houver conexão. Não altera o backup pessoal.',
                ),
                value: _autoSync ?? false,
                onChanged: _busy || !_shareLibrary
                    ? null
                    : (value) => setState(() => _autoSync = value),
              ),
              if (_autoSync == null && _shareLibrary)
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () async {
                          setState(() => _autoSync = true);
                          await _change();
                        },
                  child: const Text('Ativar novo padrão de sincronização'),
                ),
            ],
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy || _choosingPhoto ? null : () => _change(),
              child: Text(
                widget.privacyOnly
                    ? 'Salvar privacidade'
                    : _exists
                    ? 'Salvar perfil'
                    : 'Criar perfil',
              ),
            ),
            if (widget.privacyOnly &&
                widget.onSyncLibrary != null &&
                _original?.shareLibrary == true) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy || !_shareLibrary ? null : _syncLibrary,
                icon: const Icon(Icons.sync_rounded),
                label: const Text('Sincronizar agora'),
              ),
              const Text(
                'A sincronização manual usa as preferências de privacidade já salvas.',
              ),
            ],
            if (!widget.privacyOnly && _exists && _savedUsername != null) ...[
              const SizedBox(height: MiauSpacing.buttonGap),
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
          ],
        ],
      ),
    ),
  );
}
