part of 'main.dart';

class AchievementRows extends StatefulWidget {
  const AchievementRows({super.key, required this.rows});
  final List<({String name, bool unlocked, String detail})> rows;

  @override
  State<AchievementRows> createState() => _AchievementRowsState();
}

class _AchievementRowsState extends State<AchievementRows> {
  bool? unlocked;
  String order = 'original';

  @override
  Widget build(BuildContext context) {
    final count = widget.rows.where((row) => row.unlocked).length;
    final visible = widget.rows
        .where((row) => unlocked == null || row.unlocked == unlocked)
        .toList();
    if (order == 'name') {
      visible.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
    } else if (order == 'unlocked') {
      visible.sort(
        (a, b) => (b.unlocked ? 1 : 0).compareTo(a.unlocked ? 1 : 0),
      );
    } else if (order == 'rarity') {
      visible.sort(
        (a, b) => (achievementRarity(a.detail) ?? 101).compareTo(
          achievementRarity(b.detail) ?? 101,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$count/${widget.rows.length} desbloqueados',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (widget.rows.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: LinearProgressIndicator(
              value: count / widget.rows.length,
              borderRadius: BorderRadius.circular(8),
              semanticsLabel: 'Progresso de conquistas',
            ),
          ),
        Wrap(
          spacing: 4,
          children: [
            for (final option in [null, true, false])
              ChoiceChip(
                label: Text(
                  option == null
                      ? 'Todos'
                      : option
                      ? 'Obtidos'
                      : 'Bloqueados',
                ),
                selected: unlocked == option,
                onSelected: (_) => setState(() => unlocked = option),
              ),
          ],
        ),
        DropdownButton<String>(
          value: order,
          isExpanded: true,
          items: const [
            DropdownMenuItem(value: 'original', child: Text('Ordem original')),
            DropdownMenuItem(value: 'name', child: Text('Nome')),
            DropdownMenuItem(
              value: 'unlocked',
              child: Text('Obtidos primeiro'),
            ),
            DropdownMenuItem(
              value: 'rarity',
              child: Text('Mais raros primeiro'),
            ),
          ],
          onChanged: (value) {
            if (value != null) setState(() => order = value);
          },
        ),
        for (final row in visible)
          Card(
            elevation: 0,
            child: ListTile(
              leading: Icon(
                row.unlocked
                    ? Icons.emoji_events_rounded
                    : Icons.lock_outline_rounded,
                color: row.unlocked
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              title: Text(row.name),
              subtitle: Text(
                [
                  if (row.detail.isNotEmpty) row.detail,
                  row.unlocked ? 'Obtido' : 'Bloqueado',
                ].join(' · '),
              ),
            ),
          ),
        if (visible.isEmpty) const Text('Nenhuma conquista neste filtro.'),
      ],
    );
  }
}

IconData mediaKindIcon(MediaKind kind) => switch (kind) {
  MediaKind.series => Icons.tv_rounded,
  MediaKind.film => Icons.movie_outlined,
  MediaKind.anime => Icons.auto_awesome_rounded,
  MediaKind.game => Icons.sports_esports_outlined,
  MediaKind.book => Icons.menu_book_outlined,
};

String formatRuntime(int minutes) => minutes < 60
    ? '$minutes min'
    : minutes % 60 == 0
    ? '${minutes ~/ 60}h'
    : '${minutes ~/ 60}h ${minutes % 60}min';

bool hasGameAchievements(MediaEntry entry) =>
    entry.kind == MediaKind.game &&
    (entry.steamAppId != null || entry.playStation.isNotEmpty);

List<String> gameSourceLabels(MediaEntry entry) {
  if (entry.kind != MediaKind.game) return const [];
  return <String>{
    if (entry.steamAppId != null ||
        entry.steamMinutes != null ||
        entry.source.toLowerCase() == 'steam')
      'Steam',
    for (final game in entry.playStation.values)
      if (game.platform.trim().isNotEmpty)
        game.platform.trim()
      else
        'PlayStation',
    if (entry.playStation.isEmpty &&
        entry.source.toLowerCase().contains('playstation'))
      'PlayStation',
  }.toList();
}

class GameSourceLabels extends StatelessWidget {
  const GameSourceLabels({super.key, required this.entry});
  final MediaEntry entry;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final label in gameSourceLabels(entry))
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.secondaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: colors.onSecondaryContainer,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

String lastSyncLabel(int? timestamp) {
  if (timestamp == null || timestamp <= 0) return 'Ainda não sincronizado';
  final date = DateTime.fromMillisecondsSinceEpoch(timestamp).toLocal();
  String pad(int value) => value.toString().padLeft(2, '0');
  return 'Última sincronização: ${pad(date.day)}/${pad(date.month)}/${date.year} ${pad(date.hour)}:${pad(date.minute)}';
}

Color cardActionColor(Brightness brightness) =>
    brightness == Brightness.dark ? Colors.white : Colors.black87;

class GamePlatformChips extends StatelessWidget {
  const GamePlatformChips({
    super.key,
    required this.selected,
    required this.onChanged,
  });
  final GamePlatformFilter selected;
  final ValueChanged<GamePlatformFilter> onChanged;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      spacing: 6,
      children: [
        for (final value in GamePlatformFilter.values)
          ChoiceChip(
            visualDensity: VisualDensity.compact,
            label: Text(switch (value) {
              GamePlatformFilter.all => 'Todas as plataformas',
              GamePlatformFilter.steam => 'Steam',
              GamePlatformFilter.playstation => 'PlayStation',
              GamePlatformFilter.unlinked => 'Sem vínculo',
            }),
            selected: selected == value,
            onSelected: (_) => onChanged(value),
          ),
      ],
    ),
  );
}

class GameCompletionSummary extends StatelessWidget {
  const GameCompletionSummary({super.key, required this.entry});
  final MediaEntry entry;

  @override
  Widget build(BuildContext context) {
    final percent = gameAchievementPercent(entry);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            if (entry.status == MediaStatus.completed)
              const Chip(label: Text('Zerado')),
            if (entry.gameHundredPercent)
              const Chip(label: Text('100% do jogo')),
            if (entry.gamePlatinum || hasSyncedPlatinum(entry))
              const Chip(label: Text('Platinado')),
          ],
        ),
        if (percent != null) ...[
          Text('Conquistas: $percent%'),
          LinearProgressIndicator(value: percent / 100),
        ],
      ],
    );
  }
}
