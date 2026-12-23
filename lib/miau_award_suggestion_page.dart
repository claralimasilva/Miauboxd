// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_cache.dart';
import 'catalog.dart';
import 'library.dart';
import 'miau_award_service.dart';
import 'miau_awards.dart';
import 'miau_spacing.dart';

/// The catalog is queried only on explicit search, never on each keystroke.
class AwardSuggestionPage extends StatefulWidget {
  const AwardSuggestionPage({
    super.key,
    required this.service,
    this.year = 2026,
    this.onOpenWork,
    this.booksEnabled = false,
    this.booksOnly = false,
  });
  final int year;
  final bool booksEnabled;
  final bool booksOnly;
  final MiauAwardService service;
  final Future<void> Function(MediaEntry)? onOpenWork;
  @override
  State<AwardSuggestionPage> createState() => _AwardSuggestionPageState();
}

class _AwardSuggestionPageState extends State<AwardSuggestionPage> {
  final client = http.Client();
  final query = TextEditingController();
  late AwardCategory category = widget.booksOnly
      ? AwardCategory.bestBook
      : AwardCategory.bestFilm;
  List<MediaEntry> rows = [];
  bool busy = false;
  String? message;
  String? user;
  bool checking = true;

  @override
  void initState() {
    super.initState();
    account();
  }

  Future<void> account() async {
    try {
      final value = await widget.service.account();
      if (mounted) setState(() => user = value);
    } catch (_) {
      if (mounted) {
        setState(() => message = 'Não foi possível verificar sua conta.');
      }
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  void dispose() {
    query.dispose();
    client.close();
    super.dispose();
  }

  Future<void> search() async {
    if (busy || user == null || query.text.trim().length < 2) return;
    setState(() {
      busy = true;
      rows = [];
      message = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final catalog = Catalog(
        ApiCacheClient(
          client,
          prefs,
          closeInner: false,
          isCancelled: () => !mounted,
        ),
      );
      final found = await catalog.search(category.kind, query.text.trim());
      if (mounted) {
        setState(() {
          rows = uniqueCatalogWorks(found)
              .where((e) => awardCatalogId(e) != null)
              .take(20)
              .toList();
          if (rows.isEmpty) message = 'Nenhuma obra encontrada.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => message =
              'Não foi possível consultar o catálogo. Tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit(MediaEntry entry) async {
    final accountId = user;
    if (busy || accountId == null) return;
    final id = awardCatalogId(entry);
    if (id == null) return;
    final selectedCategory = category;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enviar indicação?'),
        content: Text(
          '${entry.title} · ${selectedCategory.label}. A indicação será verificada antes de entrar na cédula.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Indicar'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final added = await widget.service.suggest(
        widget.year,
        selectedCategory,
        id,
        entry.title,
        accountId,
      );
      if (mounted) {
        setState(() {
          message = added
              ? 'Indicação enviada para verificação.'
              : 'Obra já indicada ou já presente na cédula.';
          rows = [];
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => message = 'Não foi possível enviar. Confira se o período de indicações está aberto e se ainda há vagas no seu limite.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.booksOnly
            ? 'Indicar livro (${widget.year})'
            : 'Indicar uma obra',
      ),
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              widget.booksOnly
                  ? 'Suplemento de livros ${widget.year} · Indique obras para Melhor Livro e Pior Livro sem alterar as categorias já abertas.'
                  : 'Edição ${widget.year} · Obras de qualquer ano, já lançadas. Até três indicações por conta em cada categoria.',
            ),
            if (checking || busy) const LinearProgressIndicator(),
            if (!checking && user == null)
              const Text('Entre na Conta Miau pelo Perfil para indicar obras.'),
            if (user != null) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<AwardCategory>(
                initialValue: category,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Categoria'),
                items: [
                  for (final c in AwardCategory.values)
                    if (widget.booksOnly
                        ? c.kind == MediaKind.book
                        : (c.kind != MediaKind.book || widget.booksEnabled))
                      DropdownMenuItem(
                        value: c,
                        child: Text(
                          '${c.prize.label} · ${c.label}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                ],
                onChanged: busy
                    ? null
                    : (value) {
                        if (value != null) {
                          setState(() {
                            category = value;
                            rows = [];
                            message = null;
                          });
                        }
                      },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: query,
                enabled: !busy,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => search(),
                decoration: const InputDecoration(
                  labelText: 'Buscar no catálogo',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: busy ? null : search,
                icon: const Icon(Icons.search),
                label: const Text('Buscar'),
              ),
              for (final entry in rows)
                ListTile(
                  onTap: busy || widget.onOpenWork == null
                      ? null
                      : () => widget.onOpenWork!(entry),
                  title: Text(entry.title),
                  subtitle: Text(
                    entry.releaseYear.isEmpty
                        ? entry.source
                        : '${entry.releaseYear} · ${entry.source}',
                  ),
                  trailing: IconButton(
                    tooltip: 'Indicar',
                    onPressed: busy ? null : () => submit(entry),
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ),
            ],
            if (message != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(message!, textAlign: TextAlign.center),
              ),
          ],
        ),
      ),
    ),
  );
}
