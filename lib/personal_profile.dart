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
    final dark = colors.brightness == Brightness.dark;
    final accent = colors.primary;
    final base = colors.primaryContainer;
    final ink = colors.onPrimaryContainer;
    final tile = Color.lerp(
      Colors.white,
      dark ? accent : base,
      dark ? .18 : .28,
    )!;
    final tileInk = Color.lerp(Colors.black, dark ? base : ink, .55)!;
    final rows = <(String, String, IconData)>[
      (
        'Séries concluídas',
        '${summary.completed[MediaKind.series]}',
        Icons.tv_rounded,
      ),
      (
        'Filmes concluídos',
        '${summary.completed[MediaKind.film]}',
        Icons.movie_creation_outlined,
      ),
      (
        'Animes concluídos',
        '${summary.completed[MediaKind.anime]}',
        Icons.pets_rounded,
      ),
      (
        'Jogos concluídos',
        '${summary.completed[MediaKind.game]}',
        Icons.sports_esports_outlined,
      ),
      ('Episódios registrados', '${summary.episodes}', Icons.layers_outlined),
      ('Em andamento', '${summary.active}', Icons.menu_book_rounded),
    ];
    String hours(int minutes) => '${minutes ~/ 60}h ${minutes % 60}min';
    final extra = <(IconData, String)>[
      if (includeTime)
        (
          Icons.schedule_rounded,
          'Assistidas: ${hours(summary.watchedMinutes)}',
        ),
      if (includeTime)
        (
          Icons.sports_esports_outlined,
          'Jogadas: ${hours(summary.manualGameMinutes)}',
        ),
      if (includeRating)
        (
          Icons.star_border_rounded,
          'Nota média: ${summary.averageRating?.toStringAsFixed(1).replaceAll('.', ',') ?? '—'}',
        ),
      if (includeFavorites)
        (Icons.favorite_rounded, 'Favoritos: ${summary.favorites}'),
    ];
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
      child: SizedBox(
        width: 360,
        height: story ? 640 : 360,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [base, Color.lerp(base, colors.surface, .24)!],
              ),
            ),
            child: CustomPaint(
              painter: _ProfileDecorations(
                accent: accent,
                base: base,
                ink: ink,
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(18, story ? 38 : 27, 18, 10),
                child: DefaultTextStyle(
                  style: TextStyle(
                    fontFamily: 'Nunito',
                    color: ink,
                    fontSize: 12,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.favorite_border_rounded,
                            color: ink,
                            size: 17,
                          ),
                          Expanded(
                            child: Text(
                              name ?? 'Minha biblioteca',
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'Fredoka',
                                fontSize: story ? 26 : 21,
                                fontWeight: FontWeight.w600,
                                color: ink,
                              ),
                            ),
                          ),
                          Icon(
                            Icons.favorite_border_rounded,
                            color: ink,
                            size: 17,
                          ),
                        ],
                      ),
                      Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: tile,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: accent.withValues(alpha: .65),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.pets_rounded,
                                size: 12,
                                color: tileInk,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '${summary.total} obras na biblioteca',
                                style: TextStyle(
                                  color: tileInk,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Icon(
                                Icons.pets_rounded,
                                size: 12,
                                color: tileInk,
                              ),
                            ],
                          ),
                        ),
                      ),
                      for (var i = 0; i < rows.length; i += 2)
                        Row(
                          children: [
                            for (final row in rows.skip(i).take(2))
                              Expanded(
                                child: Container(
                                  height: story ? 72 : 42,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 3,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: tile,
                                    borderRadius: BorderRadius.circular(
                                      story ? 22 : 16,
                                    ),
                                    border: Border.all(
                                      color: accent.withValues(alpha: .7),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: story ? 40 : 27,
                                        height: story ? 40 : 27,
                                        decoration: BoxDecoration(
                                          color: Color.lerp(tile, accent, .28),
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Icon(
                                          row.$3,
                                          size: story ? 24 : 16,
                                          color: tileInk,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Expanded(
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Flexible(
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: Text(
                                                  row.$2,
                                                  style: TextStyle(
                                                    fontFamily: 'Fredoka',
                                                    fontSize: story ? 27 : 18,
                                                    fontWeight: FontWeight.w600,
                                                    color: tileInk,
                                                    height: 1,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: Text(
                                                row.$1,
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  color: tileInk,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      if (extra.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surface.withValues(alpha: .3),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: accent.withValues(alpha: .7),
                            ),
                          ),
                          child: Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              for (final item in extra)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(item.$1, size: 12, color: ink),
                                    const SizedBox(width: 4),
                                    Text(
                                      item.$2,
                                      style: TextStyle(
                                        color: ink,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      // Use only the original brand asset; no extra mascot.
                      Image.asset(
                        'assets/logo.png',
                        height: story ? 63 : 36,
                        fit: BoxFit.contain,
                        excludeFromSemantics: true,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Vector ornaments share the current palette and add no image assets.
class _ProfileDecorations extends CustomPainter {
  const _ProfileDecorations({
    required this.accent,
    required this.base,
    required this.ink,
  });

  final Color accent;
  final Color base;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..isAntiAlias = true;
    paint
      ..color = accent.withValues(alpha: .7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        const Radius.circular(24),
      ).deflate(2),
      paint,
    );
    paint
      ..strokeWidth = 1
      ..color = accent.withValues(alpha: .35);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        const Radius.circular(24),
      ).deflate(6),
      paint,
    );
    paint.style = PaintingStyle.fill;
    // Small scalloped edge, with enough room for the original logo.
    paint.color = Color.lerp(base, accent, .22)!;
    for (var x = -12.0; x < size.width + 20; x += 32) {
      canvas.drawCircle(Offset(x, size.height + 10), 25, paint);
    }

    final cx = size.width / 2;
    final y = 13.0;
    final ribbon = Path()
      ..moveTo(cx - 5, y)
      ..cubicTo(cx - 21, y - 15, cx - 48, y - 12, cx - 43, y + 2)
      ..cubicTo(cx - 39, y + 14, cx - 18, y + 10, cx - 5, y + 2)
      ..moveTo(cx + 5, y)
      ..cubicTo(cx + 21, y - 15, cx + 48, y - 12, cx + 43, y + 2)
      ..cubicTo(cx + 39, y + 14, cx + 18, y + 10, cx + 5, y + 2)
      ..close();
    paint.color = Color.lerp(base, accent, .8)!;
    canvas.drawPath(ribbon, paint);
    paint.color = ink.withValues(alpha: .85);
    canvas.drawCircle(Offset(cx, y), 5, paint);

    void sparkle(double x, double y, double radius) {
      final shape = Path()
        ..moveTo(x, y - radius)
        ..quadraticBezierTo(x + 1, y - 1, x + radius, y)
        ..quadraticBezierTo(x + 1, y + 1, x, y + radius)
        ..quadraticBezierTo(x - 1, y + 1, x - radius, y)
        ..quadraticBezierTo(x - 1, y - 1, x, y - radius)
        ..close();
      paint.color = ink.withValues(alpha: .75);
      canvas.drawPath(shape, paint);
    }

    void paw(double x, double y) {
      paint.color = accent.withValues(alpha: .65);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, y + 3), width: 11, height: 8),
        paint,
      );
      for (final offset in const [
        Offset(-6, -3),
        Offset(-2, -6),
        Offset(3, -6),
        Offset(7, -2),
      ]) {
        canvas.drawCircle(Offset(x, y) + offset, 2.6, paint);
      }
    }

    sparkle(24, 20, 7);
    sparkle(size.width - 24, 20, 7);
    paw(22, size.height - 37);
    paw(size.width - 22, size.height - 37);
    sparkle(46, size.height - 15, 5);
    sparkle(size.width - 46, size.height - 15, 5);
  }

  @override
  bool shouldRepaint(covariant _ProfileDecorations oldDelegate) =>
      accent != oldDelegate.accent ||
      base != oldDelegate.base ||
      ink != oldDelegate.ink;
}
