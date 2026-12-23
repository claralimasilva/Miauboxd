import 'dart:convert';
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';
import 'miau_rewards.dart';
import 'miau_spacing.dart';
import 'share_image_file.dart';

class MiauMedal extends StatelessWidget {
  const MiauMedal({
    super.key,
    required this.reward,
    this.unlocked = true,
    this.size = 88,
  });
  final MiauReward reward;
  final bool unlocked;
  final double size;
  @override
  Widget build(BuildContext context) {
    final color = switch (reward.metric) {
      RewardMetric.games || RewardMetric.playedHours => const Color(0xFFB9DAD2),
      RewardMetric.books => const Color(0xFFFFE0B2),
      RewardMetric.platinum => const Color(0xFFD8DDED),
      RewardMetric.anime => const Color(0xFFE5D2FA),
      _ => const Color(0xFFFFD4E4),
    };
    return Opacity(
      opacity: unlocked ? 1 : .4,
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _MedalPainter(color),
          child: Align(
            alignment: const Alignment(0, .72),
            child: Icon(
              !unlocked
                  ? Icons.lock_outline
                  : reward.metric == RewardMetric.books
                  ? Icons.menu_book_rounded
                  : Icons.star_rounded,
              size: size * .21,
              color: const Color(0xFF805335),
            ),
          ),
        ),
      ),
    );
  }
}

class _MedalPainter extends CustomPainter {
  _MedalPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    final fill = Paint()..color = color;
    final line = Paint()
      ..color = const Color(0xFF9D657C)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(const Offset(50, 46), 43, fill);
    canvas.drawCircle(const Offset(50, 46), 40, line);
    final ribbon = Path()
      ..moveTo(29, 73)
      ..lineTo(23, 98)
      ..lineTo(43, 89)
      ..lineTo(50, 98)
      ..lineTo(57, 89)
      ..lineTo(77, 98)
      ..lineTo(71, 73)
      ..close();
    canvas.drawPath(ribbon, Paint()..color = const Color(0xFFE5A4BD));
    final head = Path()
      ..moveTo(25, 37)
      ..lineTo(24, 17)
      ..quadraticBezierTo(26, 12, 40, 29)
      ..quadraticBezierTo(50, 25, 60, 29)
      ..quadraticBezierTo(74, 12, 76, 17)
      ..lineTo(75, 37)
      ..quadraticBezierTo(90, 66, 50, 68)
      ..quadraticBezierTo(10, 66, 25, 37)
      ..close();
    canvas.drawPath(head, Paint()..color = const Color(0xFFFFF8F4));
    canvas.drawPath(head, line);
    for (final x in [36.0, 64.0]) {
      canvas.drawArc(
        Rect.fromCenter(center: Offset(x, 45), width: 10, height: 9),
        3.14,
        3.14,
        false,
        line,
      );
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, 53), width: 8, height: 5),
        Paint()..color = const Color(0xFFF4B0C3),
      );
    }
    canvas.drawCircle(
      const Offset(50, 51),
      2,
      Paint()..color = const Color(0xFF9D657C),
    );
    canvas.drawArc(const Rect.fromLTWH(42, 52, 8, 7), 0, 3.14, false, line);
    canvas.drawArc(const Rect.fromLTWH(50, 52, 8, 7), 0, 3.14, false, line);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MedalPainter oldDelegate) =>
      color != oldDelegate.color;
}

Future<void> showMiauRewardPopup(
  BuildContext context,
  List<MiauReward> rewards,
) async {
  if (rewards.isEmpty) return;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Conquista desbloqueada!'),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final reward in rewards) ...[
                MiauMedal(reward: reward),
                Text(reward.title, textAlign: TextAlign.center),
                Text('${reward.target} · ${rewardLabels[reward.metric]}'),
                TextButton.icon(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => _RewardShare(reward: reward),
                    ),
                  ),
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('Compartilhar medalha'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
      ],
    ),
  );
}

class MiauRewardsPage extends StatefulWidget {
  const MiauRewardsPage({
    super.key,
    required this.entries,
    required this.prefs,
  });
  final List<MediaEntry> entries;
  final SharedPreferences prefs;
  @override
  State<MiauRewardsPage> createState() => _MiauRewardsPageState();
}

class _MiauRewardsPageState extends State<MiauRewardsPage> {
  Map<String, String> unlocked = {};
  List<MiauGoal> goals = [];
  Set<String> completed = {};
  bool error = false;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final store = MiauRewardStore(widget.prefs);
      await store.unlock(widget.entries);
      final rows = store.read();
      final saved = readMiauGoals(widget.prefs);
      await unlockMiauGoals(widget.prefs, widget.entries);
      if (mounted) {
        setState(() {
          unlocked = rows;
          goals = saved;
          completed = completedMiauGoalIds(widget.prefs);
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = true);
    }
  }

  Future<void> save(List<MiauGoal> next) async {
    if (saving || error) return;
    setState(() => saving = true);
    try {
      if (!await widget.prefs.setString(
        miauGoalsKey,
        jsonEncode(next.map((goal) => goal.toJson()).toList()),
      )) {
        throw StateError('save');
      }
      final fresh = await unlockMiauGoals(widget.prefs, widget.entries);
      if (mounted) {
        setState(() {
          goals = next;
          completed = completedMiauGoalIds(widget.prefs);
        });
        if (fresh.isNotEmpty) await showMiauGoalPopup(context, fresh);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível salvar a meta.')),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> add(bool annual, {MiauGoalPreset? preset}) async {
    final goal = await showDialog<MiauGoal>(
      context: context,
      builder: (_) => _GoalEditor(annual: annual, preset: preset),
    );
    if (mounted && goal != null) await save([...goals, goal]);
  }

  @override
  Widget build(BuildContext context) {
    final progress = rewardProgress(widget.entries);
    return Scaffold(
      appBar: AppBar(title: const Text('Conquistas Miauboxd')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (error)
            const Text(
              'Não foi possível ler os dados. Os registros foram preservados.',
            ),
          Text(
            '${unlocked.length}/${miauRewards.length} medalhas',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          for (final reward in miauRewards)
            Card(
              child: ListTile(
                leading: MiauMedal(
                  reward: reward,
                  unlocked: unlocked.containsKey(reward.id),
                  size: 60,
                ),
                title: Text(reward.title),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${rewardLabels[reward.metric]} · ${progress[reward.metric]}/${reward.target}',
                    ),
                    LinearProgressIndicator(
                      value: (progress[reward.metric]! / reward.target)
                          .clamp(0.0, 1.0)
                          .toDouble(),
                    ),
                  ],
                ),
                trailing: unlocked.containsKey(reward.id)
                    ? IconButton(
                        tooltip: 'Compartilhar medalha',
                        icon: const Icon(Icons.share_outlined),
                        onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => _RewardShare(reward: reward),
                          ),
                        ),
                      )
                    : const Icon(Icons.lock_outline),
              ),
            ),
          for (final annual in [true, false]) ...[
            const SizedBox(height: 20),
            Text(
              annual ? 'Metas anuais' : 'Desafios pessoais',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            OutlinedButton.icon(
              onPressed: saving || error ? null : () => add(annual),
              icon: const Icon(Icons.add),
              label: Text(annual ? 'Nova meta anual' : 'Novo desafio'),
            ),
            ExpansionTile(
              initiallyExpanded: !goals.any((goal) => goal.annual == annual),
              title: const Text('Sugestões prontas'),
              subtitle: const Text('Escolha e personalize antes de salvar'),
              children: [
                for (final preset
                    in annual ? annualGoalPresets : personalChallengePresets)
                  ListTile(
                    title: Text(preset.title),
                    subtitle: Text(
                      '${preset.target} · ${rewardLabels[preset.metric]}${annual ? '' : ' · ${preset.days} dias'}',
                    ),
                    trailing: const Icon(Icons.add_circle_outline),
                    onTap: saving || error
                        ? null
                        : () => add(annual, preset: preset),
                  ),
              ],
            ),
            for (final goal in goals.where((goal) => goal.annual == annual))
              Card(
                child: ListTile(
                  leading: MiauGoalCat(annual: goal.annual, size: 48),
                  title: Text(goal.title),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${rewardLabels[goal.metric]} · ${goal.progress(widget.entries)}/${goal.target}',
                      ),
                      if (completed.contains(goal.id))
                        Text(
                          goal.annual
                              ? 'Meta concluída!'
                              : 'Desafio concluído!',
                        ),
                      Text(
                        'Até ${MaterialLocalizations.of(context).formatCompactDate(goal.end.subtract(const Duration(days: 1)))}',
                      ),
                      LinearProgressIndicator(
                        value: (goal.progress(widget.entries) / goal.target)
                            .clamp(0.0, 1.0)
                            .toDouble(),
                      ),
                    ],
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: MiauSpacing.buttonGap,
                    children: [
                      if (completed.contains(goal.id))
                        IconButton(
                          tooltip: 'Compartilhar conclusão',
                          icon: const Icon(Icons.share_outlined),
                          onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => _RewardShare(
                                reward: MiauReward(
                                  goal.id,
                                  goal.title,
                                  goal.metric,
                                  goal.target,
                                ),
                                goal: goal,
                              ),
                            ),
                          ),
                        ),
                      IconButton(
                        tooltip: 'Excluir meta',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: saving
                            ? null
                            : () async {
                                final confirmed = await showDialog<bool>(
                                  context: context,
                                  builder: (context) => AlertDialog(
                                    title: const Text('Excluir meta?'),
                                    actionsOverflowButtonSpacing:
                                        MiauSpacing.buttonGap,
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(context, false),
                                        child: const Text('Cancelar'),
                                      ),
                                      FilledButton(
                                        onPressed: () =>
                                            Navigator.pop(context, true),
                                        child: const Text('Excluir'),
                                      ),
                                    ],
                                  ),
                                );
                                if (mounted && confirmed == true) {
                                  await save(
                                    goals
                                        .where((item) => item.id != goal.id)
                                        .toList(),
                                  );
                                }
                              },
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _GoalEditor extends StatefulWidget {
  const _GoalEditor({required this.annual, this.preset});
  final bool annual;
  final MiauGoalPreset? preset;
  @override
  State<_GoalEditor> createState() => _GoalEditorState();
}

class _GoalEditorState extends State<_GoalEditor> {
  late final title = TextEditingController(text: widget.preset?.title ?? '');
  late final target = TextEditingController(
    text: (widget.preset?.target ?? 10).toString(),
  );
  final form = GlobalKey<FormState>();
  late RewardMetric metric = widget.preset?.metric ?? RewardMetric.works;
  late int days = widget.preset?.days ?? 30;
  @override
  void dispose() {
    title.dispose();
    target.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.annual ? 'Meta anual' : 'Desafio pessoal'),
    content: Form(
      key: form,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: title,
              decoration: const InputDecoration(labelText: 'Nome'),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Informe um nome'
                  : null,
            ),
            DropdownButton<RewardMetric>(
              isExpanded: true,
              value: metric,
              items: [
                for (final option in RewardMetric.values.where(
                  (value) => value != RewardMetric.platinum,
                ))
                  DropdownMenuItem(
                    value: option,
                    child: Text(rewardLabels[option]!),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => metric = value);
              },
            ),
            TextFormField(
              controller: target,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Quantidade'),
              validator: (value) => (int.tryParse(value ?? '') ?? 0) <= 0
                  ? 'Informe uma quantidade positiva'
                  : null,
            ),
            if (!widget.annual)
              DropdownButton<int>(
                value: days,
                items: [
                  for (final option in [7, 14, 30, 60, 90])
                    DropdownMenuItem(
                      value: option,
                      child: Text('$option dias'),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => days = value);
                },
              ),
          ],
        ),
      ),
    ),
    actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          if (!form.currentState!.validate()) return;
          final now = DateTime.now();
          final start = widget.annual
              ? DateTime(now.year)
              : DateTime(now.year, now.month, now.day);
          final end = widget.annual
              ? DateTime(now.year + 1)
              : DateTime(now.year, now.month, now.day + days);
          Navigator.pop(
            context,
            MiauGoal(
              id: now.microsecondsSinceEpoch.toString(),
              title: title.text.trim(),
              metric: metric,
              target: int.parse(target.text),
              start: start,
              end: end,
              annual: widget.annual,
            ),
          );
        },
        child: const Text('Salvar'),
      ),
    ],
  );
}

class _RewardShare extends StatefulWidget {
  const _RewardShare({required this.reward, this.goal});
  final MiauReward reward;
  final MiauGoal? goal;
  @override
  State<_RewardShare> createState() => _RewardShareState();
}

class _RewardShareState extends State<_RewardShare> {
  final boundary = GlobalKey();
  bool busy = false;
  Future<void> share() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final render =
          boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (render == null || render.size.width <= 0) throw StateError('card');
      final image = await render.toImage(pixelRatio: 1080 / render.size.width);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null) throw StateError('image');
        final file = await createShareImage(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
          'miauboxd-medalha-${DateTime.now().microsecondsSinceEpoch}.png',
        );
        if (mounted) {
          await SharePlus.instance.share(ShareParams(files: [file]));
        }
      } finally {
        image.dispose();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível compartilhar.')),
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
        widget.goal == null ? 'Compartilhar medalha' : 'Compartilhar conclusão',
      ),
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        RepaintBoundary(
          key: boundary,
          child: Container(
            color: const Color(0xFFFFE6F0),
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                Image.asset('assets/logo.png', cacheWidth: 1086, height: 44),
                const SizedBox(height: 16),
                if (widget.goal == null)
                  MiauMedal(reward: widget.reward, size: 160)
                else ...[
                  MiauGoalCat(annual: widget.goal!.annual, size: 200),
                  Text(
                    widget.goal!.annual
                        ? 'Meta concluída!'
                        : 'Desafio concluído!',
                    style: const TextStyle(
                      color: Color(0xFF61374B),
                      fontSize: 22,
                    ),
                  ),
                ],
                Text(
                  widget.reward.title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFF61374B),
                    fontFamily: 'Quicksand',
                    fontSize: 28,
                  ),
                ),
                Text(
                  '${widget.reward.target} · ${rewardLabels[widget.reward.metric]}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Color(0xFF61374B)),
                ),
              ],
            ),
          ),
        ),
        FilledButton.icon(
          onPressed: busy ? null : share,
          icon: const Icon(Icons.share),
          label: const Text('Compartilhar imagem'),
        ),
      ],
    ),
  );
}

class MiauGoalCat extends StatelessWidget {
  const MiauGoalCat({super.key, required this.annual, this.size = 80});
  final bool annual;
  final double size;
  @override
  Widget build(BuildContext context) => Image.asset(
    annual ? 'assets/miau_goal.png' : 'assets/miau_challenge.png',
    width: size,
    height: size,
    fit: BoxFit.contain,
    errorBuilder: (_, _, _) => Icon(
      annual ? Icons.checklist_rounded : Icons.flag_rounded,
      size: size * .7,
      color: Theme.of(context).colorScheme.primary,
    ),
  );
}

Future<void> showMiauGoalPopup(
  BuildContext context,
  List<MiauGoal> goals,
) async {
  if (goals.isEmpty) return;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Você conseguiu!'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final goal in goals) ...[
              MiauGoalCat(annual: goal.annual, size: 120),
              Text(goal.annual ? 'Meta concluída!' : 'Desafio concluído!'),
              Text(goal.title, textAlign: TextAlign.center),
              TextButton.icon(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => _RewardShare(
                      reward: MiauReward(
                        goal.id,
                        goal.title,
                        goal.metric,
                        goal.target,
                      ),
                      goal: goal,
                    ),
                  ),
                ),
                icon: const Icon(Icons.share_outlined),
                label: const Text('Compartilhar'),
              ),
            ],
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
  );
}
