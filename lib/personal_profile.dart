import 'dart:io';
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';
import 'profile_summary.dart';
import 'share_temp.dart';

class PersonalProfilePage extends StatefulWidget {
  const PersonalProfilePage({
    super.key,
    required this.entries,
    required this.prefs,
  });
  final List<MediaEntry> entries;
  final SharedPreferences prefs;

  @override
  State<PersonalProfilePage> createState() => _PersonalProfilePageState();
}

class _PersonalProfilePageState extends State<PersonalProfilePage> {
  final boundary = GlobalKey();
  late final summary = ProfileSummary(widget.entries);
  late String name = widget.prefs.getString(profileNameKey) ?? '';
  bool includeName = true;
  bool includeTime = true;
  bool includeRating = true;
  bool includeFavorites = true;
  bool story = false;
  bool busy = false;

  Future<void> editName() async {
    var draft = name;
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Nome de exibição'),
        content: TextFormField(
          initialValue: name,
          onChanged: (value) => draft = value,
          maxLength: 40,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(hintText: 'Nome ou apelido'),
          onFieldSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, draft.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (!mounted || value == null) return;
    try {
      if (!await widget.prefs.setString(profileNameKey, value)) {
        throw StateError('save');
      }
      if (mounted) setState(() => name = value);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível salvar o nome. Tente novamente.'),
          ),
        );
      }
    }
  }

  Future<void> share() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final preview = boundary.currentContext;
      if (preview != null) await Scrollable.ensureVisible(preview);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final render =
          boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (render == null || render.size.width <= 0) throw StateError('preview');
      final image = await render.toImage(pixelRatio: 1080 / render.size.width);
      final bytes = await (() async {
        try {
          return await image.toByteData(format: ui.ImageByteFormat.png);
        } finally {
          image.dispose();
        }
      })();
      if (bytes == null) throw StateError('image');
      final directory = await getTemporaryDirectory();
      await pruneShareImages(directory);
      final file = File(
        '${directory.path}/miauboxd-${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path, mimeType: 'image/png')]),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Não foi possível compartilhar o perfil. Tente novamente.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Meu perfil')),
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const CircleAvatar(child: Icon(Icons.pets_rounded)),
            title: Text(profileDisplayName(name)),
            subtitle: const Text('Perfil local · não é público'),
            trailing: IconButton(
              tooltip: 'Editar nome',
              onPressed: busy ? null : editName,
              icon: const Icon(Icons.edit_outlined),
            ),
          ),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Quadrado')),
              ButtonSegment(value: true, label: Text('Stories')),
            ],
            selected: {story},
            onSelectionChanged: busy
                ? null
                : (value) => setState(() => story = value.single),
          ),
          const SizedBox(height: 12),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: RepaintBoundary(
                key: boundary,
                child: AspectRatio(
                  aspectRatio: story ? 9 / 16 : 1,
                  child: FittedBox(
                    fit: BoxFit.contain,
                    child: ProfileArtwork(
                      summary: summary,
                      name: includeName ? profileDisplayName(name) : null,
                      story: story,
                      includeTime: includeTime,
                      includeRating: includeRating,
                      includeFavorites: includeFavorites,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Estatísticas de toda a biblioteca. Horas contabilizam apenas durações registradas no Diário, sem somar Steam ou PlayStation.',
          ),
          SwitchListTile(
            title: const Text('Incluir nome'),
            value: includeName,
            onChanged: busy
                ? null
                : (value) => setState(() => includeName = value),
          ),
          SwitchListTile(
            title: const Text('Incluir horas registradas'),
            value: includeTime,
            onChanged: busy
                ? null
                : (value) => setState(() => includeTime = value),
          ),
          SwitchListTile(
            title: const Text('Incluir nota média'),
            value: includeRating,
            onChanged: busy
                ? null
                : (value) => setState(() => includeRating = value),
          ),
          SwitchListTile(
            title: const Text('Incluir total de favoritos'),
            value: includeFavorites,
            onChanged: busy
                ? null
                : (value) => setState(() => includeFavorites = value),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: busy ? null : share,
            icon: const Icon(Icons.share_outlined),
            label: Text(busy ? 'Preparando imagem…' : 'Compartilhar perfil'),
          ),
          const SizedBox(height: 8),
          const Text(
            'Somente a imagem será compartilhada. Nenhuma conta, chave de API, título de obra ou resenha será publicada.',
          ),
        ],
      ),
    ),
  );
}

class ProfileArtwork extends StatelessWidget {
  const ProfileArtwork({
    super.key,
    required this.summary,
    this.name,
    this.story = false,
    this.includeTime = true,
    this.includeRating = true,
    this.includeFavorites = true,
  });
  final ProfileSummary summary;
  final String? name;
  final bool story, includeTime, includeRating, includeFavorites;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = colors.onPrimaryContainer;
    final rows = <(String, String)>[
      ('Séries concluídas', '${summary.completed[MediaKind.series]}'),
      ('Filmes concluídos', '${summary.completed[MediaKind.film]}'),
      ('Animes concluídos', '${summary.completed[MediaKind.anime]}'),
      ('Jogos concluídos', '${summary.completed[MediaKind.game]}'),
      ('Episódios registrados', '${summary.episodes}'),
      ('Em andamento', '${summary.active}'),
    ];
    String hours(int minutes) => '${minutes ~/ 60}h ${minutes % 60}min';
    final extra = [
      if (includeTime) 'Assistidas: ${hours(summary.watchedMinutes)}',
      if (includeTime) 'Jogadas: ${hours(summary.manualGameMinutes)}',
      if (includeRating)
        'Nota média: ${summary.averageRating?.toStringAsFixed(1).replaceAll('.', ',') ?? '—'}',
      if (includeFavorites) 'Favoritos: ${summary.favorites}',
    ];
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
      child: Container(
        width: 360,
        height: story ? 640 : 360,
        color: colors.primaryContainer,
        padding: const EdgeInsets.all(16),
        child: DefaultTextStyle(
          style: TextStyle(fontFamily: 'Nunito', color: ink, fontSize: 12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (story)
                Image.asset(
                  'assets/icon.png',
                  height: 84,
                  fit: BoxFit.contain,
                  excludeFromSemantics: true,
                ),
              Text(
                name ?? 'Minha biblioteca',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: story ? 25 : 20,
                  fontWeight: FontWeight.bold,
                  color: ink,
                ),
              ),
              Text(
                '${summary.total} obras na biblioteca',
                textAlign: TextAlign.center,
              ),
              for (var i = 0; i < rows.length; i += 2)
                Row(
                  children: [
                    for (final row in rows.skip(i).take(2))
                      Expanded(
                        child: Container(
                          margin: const EdgeInsets.all(3),
                          padding: EdgeInsets.symmetric(
                            vertical: story ? 12 : 4,
                            horizontal: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            children: [
                              Text(
                                row.$2,
                                style: TextStyle(
                                  fontSize: story ? 25 : 19,
                                  fontWeight: FontWeight.bold,
                                  color: colors.onSurface,
                                ),
                              ),
                              Text(
                                row.$1,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: colors.onSurface,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              if (extra.isNotEmpty)
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 3,
                  children: [
                    for (final item in extra)
                      Text(item, style: TextStyle(color: ink, fontSize: 12)),
                  ],
                ),
              Image.asset(
                'assets/logo.png',
                height: story ? 48 : 29,
                fit: BoxFit.contain,
                excludeFromSemantics: true,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
