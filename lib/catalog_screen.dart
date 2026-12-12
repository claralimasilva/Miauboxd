// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'catalog.dart';
import 'library.dart';

const storage = FlutterSecureStorage();

class MediaPoster extends StatelessWidget {
  const MediaPoster({super.key, required this.url, this.height = 72});
  final String url;
  final double height;

  @override
  Widget build(BuildContext context) {
    final fallback = SizedBox(
      height: height,
      width: height * .7,
      child: const Icon(Icons.movie_outlined),
    );
    if (!url.startsWith('https://')) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.network(
        url,
        height: height,
        width: height * .7,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

class CatalogSettings extends StatelessWidget {
  const CatalogSettings({super.key});

  Future<void> configure(BuildContext context, String key, String title) async {
    final controller = TextEditingController(
      text: await storage.read(key: key) ?? '',
    );
    if (!context.mounted) {
      controller.dispose();
      return;
    }
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Chave da API'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value != null) await storage.write(key: key, value: value);
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      children: [
        ListTile(
          title: const Text('Chave OMDb'),
          subtitle: const Text('omdbapi.com/apikey.aspx'),
          onTap: () => configure(context, 'omdb', 'OMDb'),
        ),
        ListTile(
          title: const Text('Chave RAWG'),
          subtitle: const Text('rawg.io/apidocs'),
          onTap: () => configure(context, 'rawg', 'RAWG'),
        ),
        ListTile(
          leading: const Icon(Icons.help_outline_rounded),
          title: const Text('Como conseguir as chaves'),
          subtitle: const Text('Instruções para OMDb e RAWG'),
          onTap: () => showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Configurar catálogos'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'OMDb: solicite uma chave, confirme o e-mail e copie a chave recebida. Volte aos Ajustes, toque em Chave OMDb, cole e salve.',
                    ),
                    TextButton(
                      onPressed: () => launchUrl(
                        Uri.https('www.omdbapi.com', '/apikey.aspx'),
                        mode: LaunchMode.externalApplication,
                      ),
                      child: const Text('Obter chave OMDb'),
                    ),
                    const Text(
                      'RAWG: crie uma conta, acesse a área da API, copie sua chave e salve em Chave RAWG nos Ajustes.',
                    ),
                    TextButton(
                      onPressed: () => launchUrl(
                        Uri.https('rawg.io', '/apidocs'),
                        mode: LaunchMode.externalApplication,
                      ),
                      child: const Text('Obter chave RAWG'),
                    ),
                    const Text(
                      'TVmaze, Jikan e AniList não precisam de chave.',
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Fechar'),
                ),
              ],
            ),
          ),
        ),
        const ListTile(
          title: Text('Fontes do catálogo'),
          subtitle: Text(
            'OMDb / IMDb, TVmaze, Jikan / MyAnimeList, AniList e RAWG',
          ),
        ),
      ],
    ),
  );
}

class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key, required this.kind, required this.query});

  final MediaKind kind;
  final String query;

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  final client = http.Client();
  late final catalog = Catalog(client);
  late final query = TextEditingController(text: widget.query);
  List<MediaEntry> results = [];
  String message = '';
  bool busy = false;
  int page = 1;

  @override
  void dispose() {
    client.close();
    query.dispose();
    super.dispose();
  }

  Future<void> search(int requestedPage) async {
    if (busy || query.text.trim().isEmpty) return;
    setState(() {
      busy = true;
      message = '';
      if (requestedPage == 1) results = [];
    });
    try {
      final found = await catalog.search(
        widget.kind,
        query.text,
        omdb: await storage.read(key: 'omdb') ?? '',
        rawg: await storage.read(key: 'rawg') ?? '',
        page: requestedPage,
      );
      if (!mounted) return;
      setState(() {
        results = found;
        page = requestedPage;
        message = found.isEmpty ? 'Nenhum resultado.' : '';
      });
    } on CatalogException catch (error) {
      if (mounted) setState(() => message = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => message = 'Não foi possível consultar o catálogo.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> select(MediaEntry entry) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await catalog.details(
        entry,
        omdb: await storage.read(key: 'omdb') ?? '',
        rawg: await storage.read(key: 'rawg') ?? '',
      );
      if (mounted) Navigator.pop(context, result);
    } catch (_) {
      if (mounted) {
        setState(() => message = 'Detalhes indisponíveis. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Catálogo online')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: query,
          enabled: !busy,
          onSubmitted: (_) => search(1),
          decoration: const InputDecoration(labelText: 'Título da obra'),
        ),
        FilledButton(
          onPressed: busy ? null : () => search(1),
          child: const Text('Pesquisar'),
        ),
        if (busy) const LinearProgressIndicator(),
        if (message.isNotEmpty) Text(message),
        for (final entry in results)
          Card(
            child: ListTile(
              leading: MediaPoster(url: entry.poster),
              title: Text(entry.title),
              subtitle: Text(
                entry.externalRating.isEmpty
                    ? entry.source
                    : entry.externalRating,
              ),
              trailing: const Icon(Icons.add_circle_outline),
              onTap: busy ? null : () => select(entry),
            ),
          ),
        if (widget.kind != MediaKind.series)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: busy || page <= 1 ? null : () => search(page - 1),
                child: const Text('Anterior'),
              ),
              TextButton(
                onPressed: busy || results.isEmpty
                    ? null
                    : () => search(page + 1),
                child: const Text('Próxima'),
              ),
            ],
          ),
      ],
    ),
  );
}
