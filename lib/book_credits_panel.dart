// ignore_for_file: deprecated_member_use
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_cache.dart';
import 'library.dart';

/// Open Library keys are catalog identities, not URLs taken from user content.
String? bookCreditsWorkKey(MediaEntry entry) {
  if (entry.kind != MediaKind.book) return null;
  final key = RegExp(r'^openlibrary:(/works/OL[0-9]{1,12}W)$');
  for (final id in [entry.id, ...entry.externalIds]) {
    final match = key.firstMatch(id);
    if (match != null) return match.group(1);
  }
  return null;
}

class BookAuthorCredit {
  const BookAuthorCredit(this.name, this.bio, this.source);

  final String name;
  final String bio;
  final Uri source;
}

class BookAuthorCatalog {
  BookAuthorCatalog(this.client);

  final http.Client client;
  final _cache = <String, (DateTime, BookAuthorCredit?)>{};
  final _pending = <String, Future<BookAuthorCredit?>>{};
  static const timeout = Duration(seconds: 6);

  Future<BookAuthorCredit?> load(MediaEntry entry) async {
    final key = bookCreditsWorkKey(entry);
    if (key == null) return null;
    // O cache em disco substitui a memória e respeita cada tela.
    if (client is ApiCacheClient) return _fetch(key);
    final previous = _cache[key];
    if (previous != null && DateTime.now().isBefore(previous.$1)) {
      return previous.$2;
    }
    return _pending.putIfAbsent(key, () async {
      try {
        final credit = await _fetch(key);
        if (_cache.length >= 40) _cache.remove(_cache.keys.first);
        _cache[key] = (DateTime.now().add(const Duration(minutes: 15)), credit);
        return credit;
      } finally {
        _pending.remove(key);
      }
    });
  }

  Future<BookAuthorCredit?> _fetch(String key) async {
    final work = await _json('$key.json');
    if (work?['key'] != key) return null;
    final authors = work?['authors'];
    if (authors is! List) return null;
    final pattern = RegExp(r'^/authors/OL[0-9]{1,12}A$');
    final authorKey = authors
        .whereType<Map<String, dynamic>>()
        .map((row) => row['author'])
        .whereType<Map<String, dynamic>>()
        .map((row) => row['key'])
        .whereType<String>()
        .where(pattern.hasMatch)
        .firstOrNull;
    if (authorKey == null) return null;
    final author = await _json('$authorKey.json');
    if (author?['key'] != authorKey) return null;
    final name = _text(author?['name'], 240);
    if (name.isEmpty) return null;
    final bio = author?['bio'];
    return BookAuthorCredit(
      name,
      _text(bio is Map<String, dynamic> ? bio['value'] : bio, 3000),
      Uri.https('openlibrary.org', authorKey),
    );
  }

  static String _text(Object? data, int limit) {
    if (data is! String) return '';
    final cleaned = data.replaceAll(RegExp(r'<[^>]*>'), '').trim();
    return cleaned.length <= limit
        ? cleaned
        : '${cleaned.substring(0, limit)}…';
  }

  Future<Map<String, dynamic>?> _json(String path) async {
    try {
      final request = http.Request('GET', Uri.https('openlibrary.org', path))
        ..followRedirects = false
        ..headers['Accept'] = 'application/json';
      // O ApiCacheClient limita só a rede; a espera na fila não é falha.
      final response = client is ApiCacheClient
          ? await client.send(request)
          : await client.send(request).timeout(timeout);
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        return null;
      }
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(timeout)) {
        if (bytes.length + chunk.length > 512 * 1024) return null;
        bytes.addAll(chunk);
      }
      final value = jsonDecode(utf8.decode(bytes));
      return value is Map<String, dynamic> ? value : null;
    } on Exception {
      return null;
    }
  }
}

class BookCreditsPanel extends StatefulWidget {
  const BookCreditsPanel({
    super.key,
    required this.entry,
    required this.characters,
    this.showAuthor = true,
  });

  final MediaEntry? entry;
  final TextEditingController characters;
  final bool showAuthor;

  @override
  State<BookCreditsPanel> createState() => _BookCreditsPanelState();
}

class _BookCreditsPanelState extends State<BookCreditsPanel> {
  Future<BookAuthorCredit?>? _credit;

  Future<BookAuthorCredit?> _loadCredit(MediaEntry entry) async {
    if (bookCreditsWorkKey(entry) == null) return null;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return null;
    final client = ApiCacheClient(
      http.Client(),
      prefs,
      isCancelled: () => !mounted,
    );
    try {
      return await BookAuthorCatalog(client).load(entry);
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (entry != null && widget.showAuthor)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            leading: const Icon(Icons.edit_note_rounded),
            title: const Text('Autoria'),
            subtitle: Text(
              entry.bookAuthor.isEmpty ? 'Não informada' : entry.bookAuthor,
            ),
            onExpansionChanged: (expanded) {
              if (expanded && _credit == null) {
                setState(() {
                  _credit = _loadCredit(entry);
                });
              }
            },
            children: [
              FutureBuilder<BookAuthorCredit?>(
                future: _credit,
                builder: (context, state) {
                  if (state.connectionState == ConnectionState.waiting) {
                    return const LinearProgressIndicator();
                  }
                  final credit = state.data;
                  if (credit == null) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text('Sem biografia confirmada no catálogo.'),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        credit.name,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      if (credit.bio.isNotEmpty) SelectableText(credit.bio),
                      TextButton(
                        onPressed: () async => launchUrl(
                          credit.source,
                          mode: LaunchMode.externalApplication,
                        ),
                        child: const Text('Sobre a autoria na Open Library'),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          leading: const Icon(Icons.people_outline),
          title: const Text('Personagens'),
          subtitle: const Text('Sua lista · pode conter spoilers'),
          children: [
            TextField(
              controller: widget.characters,
              minLines: 2,
              maxLines: 6,
              maxLength: 2430,
              decoration: const InputDecoration(
                labelText: 'Personagens do livro',
                helperText: 'Um nome por linha, até 30 personagens',
              ),
            ),
          ],
        ),
      ],
    );
  }
}
