// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_profile_view.dart';
import 'social_remote_library.dart';

const searchCategories = [
  'Todos',
  'Séries',
  'Filmes',
  'Animes',
  'Jogos',
  'Usuários',
];
const usersSearchCategory = 5;

int searchCategoryForQuery(String query, int current) =>
    query.trim().startsWith('@') ? usersSearchCategory : current;

String peopleSearchTerm(String query) =>
    query.trim().replaceFirst(RegExp(r'^@'), '');

bool canSearchPeople(String query) {
  final term = peopleSearchTerm(query);
  return term.length >= 3 &&
      term.length <= 50 &&
      RegExp(r'^[a-zA-Z0-9_À-ÖØ-öø-ÿ -]+$').hasMatch(term);
}

class SearchCategoryBar extends StatelessWidget {
  const SearchCategoryBar({
    super.key,
    required this.selected,
    required this.onChanged,
  });
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (var i = 0; i < searchCategories.length; i++)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              visualDensity: VisualDensity.compact,
              showCheckmark: false,
              label: Text(searchCategories[i]),
              selected: selected == i,
              onSelected: (_) => onChanged(i),
            ),
          ),
      ],
    ),
  );
}

class SocialSearchResults extends StatefulWidget {
  const SocialSearchResults({
    super.key,
    required this.query,
    this.onOpen,
    this.onAccount,
    this.preview = false,
    this.onShowAll,
  });

  final String query;
  final SocialOpenWork? onOpen;
  final VoidCallback? onAccount;
  final bool preview;
  final VoidCallback? onShowAll;

  @override
  State<SocialSearchResults> createState() => _SocialSearchResultsState();
}

class _SocialSearchResultsState extends State<SocialSearchResults> {
  final _client = http.Client();
  int _generation = 0;
  bool _busy = false;
  bool _needsAccount = false;
  bool _more = false;
  String? _error;
  String? _user;
  List<SocialPerson> _people = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SocialSearchResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query) _load();
  }

  @override
  void dispose() {
    _generation++;
    _client.close();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    final request = ++_generation;
    final term = widget.query;
    setState(() {
      _busy = canSearchPeople(term);
      _error = null;
      _needsAccount = false;
      if (!append) {
        _people = [];
        _more = false;
        _user = null;
      }
    });
    if (!_busy) return;
    try {
      final cloud = MiauCloud(_client);
      await cloud.readSession();
      if (!mounted || request != _generation) return;
      final user = cloud.userId;
      if (user == null) {
        setState(() {
          _needsAccount = true;
          _people = [];
          _more = false;
          _user = null;
        });
        return;
      }
      final rows = await SocialConnections(cloud).search(
        term,
        expectedUser: user,
        after: append && user == _user ? _people.lastOrNull?.username : null,
      );
      if (!mounted || request != _generation) return;
      setState(() {
        _people = [if (append && _user == user) ..._people, ...rows];
        _user = user;
        _more = rows.length == SocialConnections.pageSize;
      });
    } catch (error) {
      if (mounted && request == _generation) {
        setState(() => _error = AppFailure.describe(error));
      }
    } finally {
      if (mounted && request == _generation) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.preview && !canSearchPeople(widget.query)) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.preview)
          Text('Usuários', style: Theme.of(context).textTheme.titleLarge),
        if (!canSearchPeople(widget.query))
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Digite pelo menos 3 caracteres do nome ou @usuário.'),
          ),
        if (_busy) const LinearProgressIndicator(),
        if (_needsAccount)
          TextButton(
            onPressed: widget.onAccount,
            child: const Text('Entre na Conta Miau para buscar usuários'),
          ),
        if (_error != null)
          TextButton(
            onPressed: _busy ? null : () => _load(),
            child: Text('$_error — Tentar novamente'),
          ),
        if (canSearchPeople(widget.query) &&
            !_busy &&
            !_needsAccount &&
            _error == null &&
            _people.isEmpty)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Nenhum usuário encontrado.'),
          ),
        for (final person in widget.preview ? _people.take(3) : _people)
          Card(
            child: ListTile(
              leading: SocialAvatar(index: person.avatar),
              title: Text(person.name),
              subtitle: Text('@${person.username}'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _user == null
                  ? null
                  : () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => VisitorSocialProfilePage(
                          profileId: person.id,
                          expectedUser: _user!,
                          onOpen: widget.onOpen,
                        ),
                      ),
                    ),
            ),
          ),
        if (widget.preview && (_people.length > 3 || _more))
          TextButton(
            onPressed: widget.onShowAll,
            child: const Text('Ver todos os usuários'),
          ),
        if (!widget.preview && _more)
          TextButton(
            onPressed: _busy ? null : () => _load(append: true),
            child: const Text('Carregar mais usuários'),
          ),
      ],
    );
  }
}
