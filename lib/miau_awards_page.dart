import 'package:flutter/material.dart';

import 'miau_awards.dart';

class MiauAwardsPage extends StatelessWidget {
  const MiauAwardsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Premiações da comunidade')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'O ano na visão dos miaus',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Primeira edição regular prevista para 2027. '
                    'Calendário e regulamento em preparação; votação ainda indisponível.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  for (final prize in AwardPrize.values)
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          children: [
                            MiauAwardTrophy(prize: prize),
                            Text(
                              prize.label,
                              style: theme.textTheme.titleLarge,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              prize == AwardPrize.gold
                                  ? 'As obras favoritas da comunidade.'
                                  : 'As obras que mais decepcionaram.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 8),
                            for (final category in AwardCategory.values.where(
                              (category) => category.prize == prize,
                            ))
                              ListTile(
                                dense: true,
                                title: Text(category.label),
                                trailing: Icon(
                                  Icons.chevron_right,
                                  color: colors.onSurfaceVariant,
                                ),
                                onTap: () => Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        AwardCategoryPage(category: category),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(builder: (_) => const AwardRulesPage()),
                    ),
                    icon: const Icon(Icons.description_outlined),
                    label: const Text('Regulamento e calendário'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => const AwardHistoryPage(),
                      ),
                    ),
                    icon: const Icon(Icons.history_rounded),
                    label: const Text('Histórico de edições'),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'As premiações são coletivas e independentes da retrospectiva pessoal Meu Ano Miau.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AwardCategoryPage extends StatelessWidget {
  const AwardCategoryPage({super.key, required this.category, this.edition});
  final AwardCategory category;
  final AwardEdition? edition;

  @override
  Widget build(BuildContext context) {
    final rows = edition?.approvedFor(category) ?? const <AwardNominee>[];
    return Scaffold(
      appBar: AppBar(title: Text(category.label)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          MiauAwardTrophy(prize: category.prize),
          Text(
            category.prize.label,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 16),
          if (edition == null)
            const Text(
              'Os indicados ainda não foram publicados.',
              textAlign: TextAlign.center,
            )
          else if (rows.isEmpty)
            const Text(
              'Nenhum indicado publicado nesta categoria.',
              textAlign: TextAlign.center,
            )
          else
            for (final row in rows)
              Card(
                child: ListTile(
                  title: Text(row.title),
                  subtitle: Text('${row.releaseYear}'),
                ),
              ),
          const SizedBox(height: 16),
          const Text(
            'Votação ainda indisponível.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class AwardRulesPage extends StatelessWidget {
  const AwardRulesPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Regulamento e calendário')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: const [
        Text('Proposta de regulamento — ainda não aprovada'),
        SizedBox(height: 16),
        ListTile(
          title: Text('Calendário sugerido'),
          subtitle: Text(
            '1º de novembro a 15 de dezembro de 2027, horário de Brasília. '
            'Resultados a partir de 16 de dezembro, após apuração.',
          ),
        ),
        ListTile(
          title: Text('Obras elegíveis'),
          subtitle: Text(
            'Estreias originais no ano da edição, identificadas pelo catálogo. '
            'Novas temporadas de obras antigas não entram nesta proposta; '
            'a regra final será divulgada antes da votação.',
          ),
        ),
        ListTile(
          title: Text('Indicação e moderação'),
          subtitle: Text(
            'Identidades e datas verificadas; duplicatas de fontes diferentes '
            'devem ser reconciliadas antes da publicação.',
          ),
        ),
        ListTile(
          title: Text('Voto independente'),
          subtitle: Text(
            'Uma Conta Miau, um voto por categoria. Participação opcional, '
            'alteração até o encerramento e possibilidade de abstenção.',
          ),
        ),
        ListTile(
          title: Text('Privacidade'),
          subtitle: Text(
            'Votos individuais privados, sem placar parcial. '
            'Resultados agregados somente depois da apuração.',
          ),
        ),
        ListTile(
          title: Text('Empate e ausência de votos'),
          subtitle: Text(
            'Empate na maior contagem: vencedores compartilhados. '
            'Sem votos válidos: categoria sem vencedor. Regra proposta.',
          ),
        ),
        ListTile(title: Text('Sem apostas ou prêmio financeiro')),
      ],
    ),
  );
}

class AwardHistoryPage extends StatelessWidget {
  const AwardHistoryPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Histórico de edições')),
    body: const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          'Nenhuma edição publicada até o momento.',
          textAlign: TextAlign.center,
        ),
      ),
    ),
  );
}

/// Original vector concept, no remote assets or image requests.
class MiauAwardTrophy extends StatelessWidget {
  const MiauAwardTrophy({super.key, required this.prize});
  final AwardPrize prize;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: 'Troféu ${prize.label}',
    child: SizedBox(
      width: 112,
      height: 112,
      child: CustomPaint(painter: _TrophyPainter(prize)),
    ),
  );
}

class _TrophyPainter extends CustomPainter {
  const _TrophyPainter(this.prize);
  final AwardPrize prize;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 112;
    canvas.save();
    canvas.translate(
      (size.width - 112 * scale) / 2,
      (size.height - 112 * scale) / 2,
    );
    canvas.scale(scale);
    final gold = Paint()..color = const Color(0xFFE5B64D);
    final light = Paint()..color = const Color(0xFFFFE7A0);
    final dark = Paint()..color = const Color(0xFF91601C);
    final stroke = Paint()
      ..color = const Color(0xFF91601C)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    if (prize == AwardPrize.gold) {
      canvas.drawArc(
        const Rect.fromLTWH(13, 30, 31, 36),
        0,
        6.28,
        false,
        Paint()
          ..color = gold.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6,
      );
      canvas.drawArc(
        const Rect.fromLTWH(68, 30, 31, 36),
        0,
        6.28,
        false,
        Paint()
          ..color = gold.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6,
      );
      final cup = Path()
        ..moveTo(28, 28)
        ..lineTo(84, 28)
        ..lineTo(77, 68)
        ..quadraticBezierTo(56, 91, 35, 68)
        ..close();
      canvas.drawPath(cup, gold);
      final cat = Path()
        ..moveTo(38, 49)
        ..lineTo(39, 24)
        ..lineTo(50, 37)
        ..lineTo(62, 37)
        ..lineTo(73, 24)
        ..lineTo(74, 49)
        ..quadraticBezierTo(84, 71, 56, 74)
        ..quadraticBezierTo(28, 71, 38, 49)
        ..close();
      canvas.drawPath(cat, light);
      canvas.drawPath(cat, stroke);
      for (final x in [46.0, 66.0]) {
        canvas.drawArc(
          Rect.fromCenter(center: Offset(x, 53), width: 9, height: 8),
          3.14,
          3.14,
          false,
          stroke,
        );
      }
      canvas.drawCircle(const Offset(56, 60), 2.5, dark);
    } else {
      canvas.drawCircle(const Offset(56, 49), 33, gold);
      for (var i = 0; i < 6; i++) {
        canvas.save();
        canvas.translate(56, 49);
        canvas.rotate(i * 0.524);
        canvas.drawOval(const Rect.fromLTWH(-32, -13, 64, 26), stroke);
        canvas.restore();
      }
      canvas.drawCircle(const Offset(56, 49), 15, light);
      canvas.drawOval(const Rect.fromLTWH(49, 50, 14, 9), dark);
      for (final p in const [
        Offset(48, 45),
        Offset(53, 41),
        Offset(59, 41),
        Offset(64, 45),
      ]) {
        canvas.drawOval(Rect.fromCenter(center: p, width: 5, height: 7), dark);
      }
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(50, 82, 12, 13),
        const Radius.circular(2),
      ),
      gold,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(32, 94, 48, 10),
        const Radius.circular(3),
      ),
      dark,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TrophyPainter oldDelegate) =>
      oldDelegate.prize != prize;
}
