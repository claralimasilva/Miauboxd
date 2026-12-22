// ignore_for_file: deprecated_member_use
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'social_attachment_picker.dart';

const socialGiphyEnabled = bool.fromEnvironment('MIAU_SOCIAL_GIPHY_ENABLED');
const _webKey = String.fromEnvironment('MIAU_GIPHY_WEB_CLIENT_KEY');
const _androidKey = String.fromEnvironment('MIAU_GIPHY_ANDROID_CLIENT_KEY');
final validGiphyId = RegExp(r'^[A-Za-z0-9]{1,64}$');
final _numberedCdnHost = RegExp(r'^media[0-9]+\.giphy\.com$');

class GiphyChoice {
  const GiphyChoice(this.id, this.title, this.url);
  final String id, title, url;
}

bool isGiphyImage(String text) {
  final url = Uri.tryParse(text);
  return url != null &&
      url.scheme == 'https' &&
      url.userInfo.isEmpty &&
      url.port == 443 &&
      !url.hasFragment &&
      (url.host == 'i.giphy.com' ||
          url.host == 'media.giphy.com' ||
          _numberedCdnHost.hasMatch(url.host));
}

/// Separate provider client. Never sends a Miau session or proxies GIPHY.
class SocialGiphy {
  SocialGiphy(this.client, this.key);
  final http.Client client;
  final String key;

  static String get platformKey {
    if (!socialGiphyEnabled) return '';
    if (kIsWeb) return _webKey;
    return defaultTargetPlatform == TargetPlatform.android ? _androidKey : '';
  }

  Future<Object?> _get(String path, Map<String, String> params) async {
    if (key.isEmpty) return null;
    final request = http.Request(
      'GET',
      Uri.https('api.giphy.com', path, {'api_key': key, ...params}),
    )..followRedirects = false;
    const timeout = Duration(seconds: 8);
    try {
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode == 404) {
        await response.stream.listen(null).cancel();
        return null;
      }
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        throw const FormatException();
      }
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(timeout)) {
        if (bytes.length + chunk.length > 512 * 1024) {
          throw const FormatException();
        }
        bytes.addAll(chunk);
      }
      final result = jsonDecode(utf8.decode(bytes));
      return result is Map ? result['data'] : null;
    } catch (_) {
      throw const FormatException('Não foi possível consultar a GIPHY.');
    }
  }

  GiphyChoice? _parse(Object? raw, String rendition) {
    if (raw is! Map ||
        raw['type'] != 'gif' ||
        (raw['rating'] != 'g' && raw['rating'] != 'pg')) {
      return null;
    }
    final id = raw['id'], images = raw['images'];
    final source = images is Map ? images[rendition] : null;
    final url = source is Map ? source['url'] : null;
    if (id is! String ||
        !validGiphyId.hasMatch(id) ||
        url is! String ||
        !isGiphyImage(url)) {
      return null;
    }
    final title = raw['title'];
    return GiphyChoice(
      id,
      title is String ? String.fromCharCodes(title.runes.take(100)) : 'GIF',
      url,
    );
  }

  Future<List<GiphyChoice>> search(String input) async {
    final query = input.trim();
    if (query.runes.length < 2 || query.runes.length > 80) return const [];
    final rows = await _get('/v1/gifs/search', {
      'q': query,
      'limit': '16',
      'rating': 'pg',
      'lang': 'pt',
    });
    if (rows is! List || rows.length > 16) {
      throw const FormatException('Resposta da GIPHY inválida.');
    }
    final choices = rows
        .map((row) => _parse(row, 'fixed_width_small_still'))
        .toList();
    if (choices.any((choice) => choice == null)) {
      throw const FormatException('Resposta da GIPHY inválida.');
    }
    return choices.cast<GiphyChoice>();
  }

  Future<GiphyChoice?> load(String id) async {
    if (!validGiphyId.hasMatch(id)) return null;
    final value = _parse(await _get('/v1/gifs/$id', {}), 'fixed_width');
    return value?.id == id ? value : null;
  }
}

Future<SocialAttachmentDraft?> loadSocialGiphy(String id) async {
  final key = SocialGiphy.platformKey;
  if (key.isEmpty) return null;
  final client = http.Client();
  try {
    final result = await SocialGiphy(client, key).load(id);
    return result == null
        ? null
        : SocialAttachmentDraft.giphy(result.id, result.url);
  } finally {
    client.close();
  }
}

Future<SocialAttachmentDraft?> pickSocialGiphy(BuildContext context) async {
  final key = SocialGiphy.platformKey;
  if (key.isEmpty) return null;
  final client = http.Client();
  try {
    final selected = await showDialog<GiphyChoice>(
      context: context,
      builder: (_) => _GiphyPicker(client: SocialGiphy(client, key)),
    );
    if (selected == null) return null;
    return SocialAttachmentDraft.giphy(selected.id, selected.url);
  } finally {
    client.close();
  }
}

class _GiphyPicker extends StatefulWidget {
  const _GiphyPicker({required this.client});
  final SocialGiphy client;
  @override
  State<_GiphyPicker> createState() => _GiphyPickerState();
}

class _GiphyPickerState extends State<_GiphyPicker> {
  final _query = TextEditingController();
  Future<List<GiphyChoice>>? _results;
  void _search() {
    if (_query.text.trim().runes.length < 2) return;
    final future = widget.client.search(_query.text);
    setState(() {
      _results = future;
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Buscar GIF'),
    content: SizedBox(
      width: 420,
      height: 350,
      child: Column(
        children: [
          TextField(
            controller: _query,
            maxLength: 80,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              labelText: 'Pesquisar GIFs',
              suffixIcon: IconButton(
                onPressed: _search,
                tooltip: 'Buscar GIFs',
                icon: const Icon(Icons.search_rounded),
              ),
            ),
          ),
          const Text('Powered by GIPHY'),
          Expanded(
            child: FutureBuilder<List<GiphyChoice>>(
              key: ObjectKey(_results),
              future: _results,
              builder: (context, state) {
                if (state.connectionState == ConnectionState.none) {
                  return const Center(
                    child: Text('Digite o que quer encontrar.'),
                  );
                }
                if (state.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final choices = state.data;
                if (choices == null) {
                  return const Center(
                    child: Text('Não foi possível buscar GIFs.'),
                  );
                }
                if (choices.isEmpty) {
                  return const Center(child: Text('Nenhum GIF encontrado.'));
                }
                return ListView.builder(
                  itemCount: choices.length,
                  itemBuilder: (context, i) {
                    final choice = choices[i];
                    return ListTile(
                      leading: SizedBox(
                        width: 72,
                        height: 50,
                        child: SocialGiphyImage(url: choice.url),
                      ),
                      title: Text(choice.title, maxLines: 2),
                      onTap: () => Navigator.pop(context, choice),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
    ],
  );
}

class SocialGiphyImage extends StatefulWidget {
  const SocialGiphyImage({super.key, required this.url});
  final String url;
  @override
  State<SocialGiphyImage> createState() => _SocialGiphyImageState();
}

class _SocialGiphyImageState extends State<SocialGiphyImage> {
  NetworkImage? _image;

  void _replace() {
    _image?.evict();
    _image = isGiphyImage(widget.url) ? NetworkImage(widget.url) : null;
  }

  @override
  void initState() {
    super.initState();
    _replace();
  }

  @override
  void didUpdateWidget(covariant SocialGiphyImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.url != oldWidget.url) _replace();
  }

  @override
  void dispose() {
    _image?.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) return const SizedBox.shrink();
    return TickerMode(
      enabled: !MediaQuery.disableAnimationsOf(context),
      child: Image(
        image: image,
        fit: BoxFit.contain,
        errorBuilder: (context, error, stack) =>
            const Icon(Icons.broken_image_outlined),
      ),
    );
  }
}
