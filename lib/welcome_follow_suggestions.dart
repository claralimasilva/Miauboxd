// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'cloud_backup.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_profiles.dart';
import 'social_profile_page.dart';

/// Only opened from the welcome flow with a confirmed account.
class WelcomeFollowSuggestionsPage extends StatefulWidget {
  const WelcomeFollowSuggestionsPage({super.key, required this.user});
  final String user;

  @override
  State<WelcomeFollowSuggestionsPage> createState() =>
      _WelcomeFollowSuggestionsPageState();
}

class _WelcomeFollowSuggestionsPageState
    extends State<WelcomeFollowSuggestionsPage> {
  final _client = http.Client();
  late final _cloud = MiauCloud(_client);
  late final _connections = SocialConnections(_cloud);
  final _pending = <String>{};
  Map<String, bool> _following = {};
  List<SocialPerson> _people = [];
  bool _busy = true, _hasProfile = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _busy = true;
        _failed = false;
      });
    }
    try {
      final profile = await SocialProfiles(
        _cloud,
      ).read(expectedUser: widget.user);
      final people = await _connections.welcomeSuggestions(
        expectedUser: widget.user,
      );
      final following = profile == null
          ? <String, bool>{}
          : await _connections.followingStatus(
              people,
              expectedUser: widget.user,
            );
      if (!mounted) return;
      setState(() {
        _hasProfile = profile != null;
        _people = people;
        _following = following;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _people = [];
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createProfile() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const SocialProfilePage()));
    if (!mounted) return;
    try {
      final profile = await SocialProfiles(
        _cloud,
      ).read(expectedUser: widget.user);
      if (mounted) setState(() => _hasProfile = profile != null);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _follow(SocialPerson person) async {
    if (_pending.contains(person.id) || _following.containsKey(person.id)) {
      return;
    }
    if (!_hasProfile) {
      await _createProfile();
      if (!mounted || !_hasProfile) return;
    }
    setState(() => _pending.add(person.id));
    try {
      await _connections.follow(person.id, expectedUser: widget.user);
      if (mounted) setState(() => _following[person.id] = !person.isPrivate);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível seguir. Tente novamente.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _pending.remove(person.id));
    }
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Encontre outros miaus')),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Icon(
                  Icons.people_outline_rounded,
                  size: 60,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  'Quem você pode seguir',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Descubra novos perfis e acompanhe as atividades da comunidade. Seguir é opcional.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                if (_busy) const Center(child: CircularProgressIndicator()),
                if (_failed)
                  TextButton(
                    onPressed: _load,
                    child: const Text('Tentar novamente'),
                  ),
                if (!_busy && !_failed && _people.isEmpty)
                  const Text(
                    'Nenhum perfil disponível agora.',
                    textAlign: TextAlign.center,
                  ),
                for (final person in _people)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: SocialAvatar(
                        index: person.avatar,
                        photoPng: person.photoPng,
                      ),
                      title: Text(
                        person.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '@${person.username}${person.username == 'clara' ? ' · Criadora do Miauboxd' : ''}',
                      ),
                      trailing: FilledButton.tonal(
                        onPressed:
                            _pending.contains(person.id) ||
                                _following.containsKey(person.id)
                            ? null
                            : () => _follow(person),
                        child: Text(
                          _pending.contains(person.id)
                              ? '…'
                              : _following[person.id] == true
                              ? 'Seguindo'
                              : _following.containsKey(person.id)
                              ? 'Solicitado'
                              : 'Seguir',
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Continuar'),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
