// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:http/http.dart' as http;

import 'cloud_backup.dart';
import 'library.dart';
import 'miau_award_moderation_page.dart';
import 'miau_award_service.dart';
import 'miau_award_results.dart';
import 'miau_award_suggestion_page.dart';

import 'miau_awards.dart';
import 'miau_spacing.dart';

class MiauAwardsPage extends StatefulWidget {
  const MiauAwardsPage({
    super.key,
    this.enabled = const bool.fromEnvironment('MIAU_AWARDS_ENABLED'),
    this.onOpenWork,
    this.service,
  });
  final bool enabled;
  final Future<void> Function(MediaEntry)? onOpenWork;
  final MiauAwardService? service;

  @override
  State<MiauAwardsPage> createState() => _MiauAwardsPageState();
}

class _MiauAwardsPageState extends State<MiauAwardsPage> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final client = http.Client();
  late final service = widget.service ?? MiauAwardService(MiauCloud(client));
  AwardEdition? edition;
  bool loading = false, failed = false;
  bool _isAdmin = false;
  DateTime? _lastManualRefresh;

  @override
  void initState() {
    super.initState();
    MiauCloud.localAccountRevision.addListener(_onAccountChanged);
    if (widget.enabled) {
      edition = MiauAwardService.cachedEdition;
      if (!MiauAwardService.hasFreshEdition) load(force: false);
      _checkAdmin();
    }
  }

  void _onAccountChanged() {
    if (!mounted) return;
    if (_isAdmin) setState(() => _isAdmin = false);
    if (widget.enabled) _checkAdmin();
  }

  Future<void> _checkAdmin() async {
    final allowed = await service.isAdmin();
    if (mounted && allowed != _isAdmin) {
      setState(() => _isAdmin = allowed);
    }
  }

  Future<void> load({bool force = true}) async {
    if (!widget.enabled || loading) return;
    if (force) {
      final now = DateTime.now();
      if (_lastManualRefresh != null &&
          now.difference(_lastManualRefresh!) < const Duration(seconds: 15)) {
        return;
      }
      _lastManualRefresh = now;
    }
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      final result = await service.current(force: force);
      if (mounted) setState(() => edition = result);
      if (force) await _checkAdmin();
    } catch (_) {
      if (mounted) {
        setState(() {
          failed = true;
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  void dispose() {
    MiauCloud.localAccountRevision.removeListener(_onAccountChanged);
    client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final showSuggest =
        widget.enabled && edition?.acceptsSuggestions(now) == true && !failed;
    final showBookSupplementSuggest =
        widget.enabled &&
        !showSuggest &&
        edition?.acceptsBookSupplementSuggestions(now) == true &&
        !failed;
    return Scaffold(
      key: _scaffoldKey,
      appBar: AppBar(
        title: const Text('Premiações da comunidade'),
        actions: [
          if (_isAdmin)
            IconButton(
              tooltip: 'Indicações pendentes',
              onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
              icon: const Icon(Icons.fact_check_outlined),
            ),
        ],
      ),
      endDrawer: _isAdmin
          ? AwardModerationDrawer(
              service: service,
              year: edition?.year,
              onChanged: () {
                _lastManualRefresh = null;
                load(force: true);
              },
            )
          : null,
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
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
                    if (loading && edition == null)
                      const LinearProgressIndicator(),
                    if (failed)
                      const Text(
                        'Não foi possível consultar. Puxe para baixo para tentar novamente.',
                        textAlign: TextAlign.center,
                      ),
                    if (edition == null)
                      const Text(
                        'Edição especial de 2026: votação prevista de 23 a 29 de dezembro. '
                        'A cédula será disponibilizada após validação das indicações.',
                        textAlign: TextAlign.center,
                      )
                    else
                      Text(
                        '${edition!.year} · ${edition!.isOpen ? 'Votação aberta' : 'Votação indisponível'}',
                        textAlign: TextAlign.center,
                      ),

                    if (edition?.hasResults == true)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.emoji_events_rounded),
                          title: Text('Vencedores de ${edition!.year}'),
                          subtitle: const Text(
                            'Resultados oficiais publicados',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => AwardResultsPage(
                                year: edition!.year,
                                read: () => service.results(edition!.year),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (showSuggest)
                      FilledButton.icon(
                        onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => AwardSuggestionPage(
                              service: service,
                              year: edition!.year,
                              booksEnabled: edition!.booksEnabled,
                              onOpenWork: widget.onOpenWork,
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Indicar uma obra'),
                      ),
                    if (showBookSupplementSuggest)
                      FilledButton.icon(
                        onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => AwardSuggestionPage(
                              service: service,
                              year: edition!.year,
                              booksEnabled: true,
                              booksOnly: true,
                              onOpenWork: widget.onOpenWork,
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.menu_book_outlined),
                        label: Text(
                          'Indicar livro (suplemento ${edition!.year})',
                        ),
                      ),
                    if ((showSuggest || showBookSupplementSuggest) && _isAdmin)
                      const SizedBox(height: MiauSpacing.buttonGap),
                    if (_isAdmin)
                      OutlinedButton.icon(
                        onPressed: () =>
                            _scaffoldKey.currentState?.openEndDrawer(),
                        icon: const Icon(Icons.fact_check_outlined),
                        label: const Text('Indicações pendentes'),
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
                              LayoutBuilder(
                                builder: (context, constraints) {
                                  final categories = AwardCategory.values
                                      .where(
                                        (category) =>
                                            category.prize == prize &&
                                            (category.kind != MediaKind.book ||
                                                edition?.booksEnabled == true),
                                      )
                                      .toList();
                                  final singleColumn =
                                      constraints.maxWidth < 200;
                                  final halfWidth =
                                      (constraints.maxWidth -
                                          MiauSpacing.buttonGap) /
                                      2;
                                  return Wrap(
                                    spacing: MiauSpacing.buttonGap,
                                    runSpacing: MiauSpacing.buttonGap,
                                    children: [
                                      for (
                                        var i = 0;
                                        i < categories.length;
                                        i++
                                      )
                                        SizedBox(
                                          width:
                                              singleColumn ||
                                                  (categories.length.isOdd &&
                                                      i ==
                                                          categories.length - 1)
                                              ? constraints.maxWidth
                                              : halfWidth,
                                          child: OutlinedButton(
                                            style: OutlinedButton.styleFrom(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 4,
                                                    vertical: 12,
                                                  ),
                                            ),
                                            onPressed: () =>
                                                Navigator.of(
                                                  context,
                                                ).push<void>(
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        AwardCategoryPage(
                                                          category:
                                                              categories[i],
                                                          edition:
                                                              loading || failed
                                                              ? _readOnlyEdition(
                                                                  edition,
                                                                )
                                                              : edition,
                                                          service:
                                                              widget.enabled
                                                              ? service
                                                              : null,
                                                          onOpenWork:
                                                              widget.onOpenWork,
                                                        ),
                                                  ),
                                                ),
                                            child: Text(
                                              categories[i].label,
                                              textAlign: TextAlign.center,
                                            ),
                                          ),
                                        ),
                                    ],
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => AwardRulesPage(edition: edition),
                        ),
                      ),
                      icon: const Icon(Icons.description_outlined),
                      label: const Text('Regulamento e calendário'),
                    ),
                    const SizedBox(height: MiauSpacing.buttonGap),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => AwardResultsHistoryPage(
                            service: widget.enabled ? service : null,
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.history_rounded),
                      label: const Text('Resultados e histórico de edições'),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'As premiações são coletivas e independentes da retrospectiva pessoal Patinhas do Ano.',
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  AwardEdition? _readOnlyEdition(AwardEdition? value) => value == null
      ? null
      : AwardEdition(
          year: value.year,
          nominees: value.nominees,
          rules: value.rules,
          opensAt: value.opensAt,
          closesAt: value.closesAt,
          nominationsOpen: value.nominationsOpen,
          hasResults: value.hasResults,
          booksEnabled: value.booksEnabled,
        );
}

/// A work sheet is itself a route, so a root Scaffold snackbar can be hidden.
Future<void> showAwardNominationNotice(BuildContext context, String message) {
  return showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (context) => AlertDialog(
      title: const Text('Indicação nas premiações'),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

class _OwnAwardSuggestions extends StatefulWidget {
  const _OwnAwardSuggestions({
    super.key,
    required this.service,
    required this.edition,
    required this.category,
  });
  final MiauAwardService service;
  final AwardEdition edition;
  final AwardCategory category;

  @override
  State<_OwnAwardSuggestions> createState() => _OwnAwardSuggestionsState();
}

class _OwnAwardSuggestionsState extends State<_OwnAwardSuggestions> {
  late Future<List<AwardSuggestionStatus>> _rows = _fetch();

  Future<List<AwardSuggestionStatus>> _fetch() =>
      widget.service.ownSuggestions(widget.edition.year, widget.category);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _rows,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return TextButton(
          onPressed: () => setState(() => _rows = _fetch()),
          child: const Text('Tentar consultar minhas indicações novamente'),
        );
      }
      final rows = snapshot.data;
      if (snapshot.connectionState != ConnectionState.done ||
          rows == null ||
          rows.isEmpty) {
        return const SizedBox.shrink();
      }
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Minhas indicações',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              for (final row in rows)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(row.title),
                  subtitle: Text(row.label),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class AwardCategoryPage extends StatefulWidget {
  const AwardCategoryPage({
    super.key,
    required this.category,
    this.edition,
    this.service,
    this.onOpenWork,
  });
  final AwardCategory category;
  final AwardEdition? edition;
  final MiauAwardService? service;
  final Future<void> Function(MediaEntry)? onOpenWork;

  @override
  State<AwardCategoryPage> createState() => _AwardCategoryPageState();
}

class _AwardCategoryPageState extends State<AwardCategoryPage> {
  String query = '';
  String? user;
  AwardReceipt? receipt;
  bool busy = false, accountError = false;
  bool openingWork = false;

  Future<void> openWork(AwardNominee nominee) async {
    final callback = widget.onOpenWork;
    final entry = nominee.catalogEntry;
    if (openingWork || callback == null || entry == null) return;
    setState(() => openingWork = true);
    try {
      await callback(entry);
    } finally {
      if (mounted) setState(() => openingWork = false);
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.edition?.isOpen == true && widget.service != null) loadReceipt();
  }

  Future<void> loadReceipt() async {
    if (busy) return;
    setState(() {
      busy = true;
      accountError = false;
      user = null;
      receipt = null;
    });
    try {
      final current = await widget.service!.account();
      final row = current == null
          ? null
          : await widget.service!.receipt(
              widget.edition!.year,
              widget.category,
              current,
            );
      if (mounted) {
        setState(() {
          user = current;
          receipt = row;
        });
      }
    } catch (_) {
      if (mounted) setState(() => accountError = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> choose(AwardNominee? nominee) async {
    final current = user;
    if (busy || current == null || widget.edition?.isOpen != true) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(nominee == null ? 'Retirar meu voto?' : 'Confirmar voto?'),
        content: Text(
          nominee == null
              ? 'Você ficará sem voto nesta categoria.'
              : 'Seu voto em ${widget.category.label}: ${nominee.title}. '
                    'Você pode alterar a escolha enquanto a votação estiver aberta.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || busy) return;
    setState(() => busy = true);
    try {
      final saved = await widget.service!.vote(
        widget.edition!.year,
        widget.category,
        nominee?.workId,
        current,
      );
      if (mounted) setState(() => receipt = saved);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Escolha registrada.')));
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          user = null;
          receipt = null;
          accountError = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Não foi possível confirmar o voto. Atualize a edição e consulte seu recibo.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final edition = widget.edition;
    final rows = edition?.approvedFor(category) ?? const <AwardNominee>[];
    final filtered = rows.where(
      (r) => r.title.toLowerCase().contains(query.trim().toLowerCase()),
    );
    final groups = [
      (
        label: 'Indicações oficiais',
        rows: filtered.where((row) => row.origin != 'community').toList(),
        empty: 'Nenhum indicado oficial encontrado.',
      ),
      (
        label: 'Indicados pela comunidade Miauboxd',
        rows: filtered.where((row) => row.origin == 'community').toList(),
        empty: query.trim().isEmpty
            ? 'As indicações aparecem aqui após aprovação.'
            : 'Nenhum indicado da comunidade encontrado.',
      ),
    ];
    final canVote =
        edition?.isOpen == true && user != null && !busy && !accountError;
    return Scaffold(
      appBar: AppBar(title: Text(category.label)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(child: MiauAwardTrophy(prize: category.prize)),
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
          else ...[
            Text('Edição ${edition.year}', textAlign: TextAlign.center),
            if (busy) const LinearProgressIndicator(),
            if (accountError)
              OutlinedButton(
                onPressed: busy ? null : loadReceipt,
                child: const Text(
                  'Não foi possível consultar seu voto. Tentar novamente',
                ),
              )
            else if (user == null && !busy && edition.isOpen)
              const Text('Entre na Conta Miau pelo Perfil para votar.'),
            if (receipt != null)
              Text(
                receipt!.workId == null ? 'Recibo: abstenção registrada.' : 'Recibo: voto registrado. A escolha aparece marcada abaixo.',
              ),
            if (rows.isNotEmpty)
              TextField(
                onChanged: (value) => setState(() => query = value),
                decoration: const InputDecoration(
                  labelText: 'Buscar indicado',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            for (final group in groups) ...[
              const SizedBox(height: 12),
              Text(group.label, style: Theme.of(context).textTheme.titleMedium),
              if (group.rows.isEmpty) Text(group.empty),
              for (final row in group.rows)
                Card(
                  child: ListTile(
                    leading: SizedBox(
                      width: 42,
                      height: 60,
                      child: row.poster.startsWith('https://')
                          ? CachedNetworkImage(
                              imageUrl: row.poster,
                              fit: BoxFit.cover,
                              memCacheWidth: 120,
                              errorWidget: (_, _, _) =>
                                  const Icon(Icons.image_outlined),
                            )
                          : const Icon(Icons.image_outlined),
                    ),
                    title: Text(row.title),
                    subtitle: Text('${row.releaseYear} · ${row.originLabel}'),
                    selected: receipt?.workId == row.workId,
                    trailing: edition.isOpen
                        ? IconButton(
                            tooltip: receipt?.workId == row.workId
                                ? 'Voto registrado'
                                : 'Votar',
                            onPressed: canVote ? () => choose(row) : null,
                            icon: Icon(
                              receipt?.workId == row.workId
                                  ? Icons.check_circle
                                  : Icons.how_to_vote_outlined,
                            ),
                          )
                        : widget.onOpenWork != null && row.catalogEntry != null
                        ? const Icon(Icons.chevron_right_rounded)
                        : null,
                    onTap:
                        openingWork ||
                            widget.onOpenWork == null ||
                            row.catalogEntry == null
                        ? null
                        : () => openWork(row),
                  ),
                ),
            ],
            if (widget.service case final service?)
              ValueListenableBuilder(
                valueListenable: MiauCloud.localAccountRevision,
                builder: (context, revision, child) => _OwnAwardSuggestions(
                  key: ValueKey(revision),
                  service: service,
                  edition: edition,
                  category: category,
                ),
              ),
            if (canVote && receipt?.workId != null)
              OutlinedButton(
                onPressed: () => choose(null),
                child: const Text('Retirar voto'),
              ),
          ],
          const SizedBox(height: 16),
          if (edition?.isOpen != true)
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
  const AwardRulesPage({super.key, this.edition});
  final AwardEdition? edition;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Regulamento e calendário')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: edition != null
          ? [
              Text('Edição ${edition!.year}'),
              const SizedBox(height: 12),
              Text(edition!.rules),
            ]
          : const [
              Text('Edição especial de 2026 — calendário previsto'),
              SizedBox(height: 16),
              ListTile(
                title: Text('Calendário sugerido'),
                subtitle: Text(
                  'Indicações até 22/12. Votação de 23 a 29/12/2026, horário de Brasília. '
                  'Resultados em 30/12, após apuração.',
                ),
              ),
              ListTile(
                title: Text('Obras elegíveis'),
                subtitle: Text(
                  'Filmes, séries, animes, jogos e livros de qualquer ano, já lançados e identificados pelo catálogo. '
                  'O Oscar 2026 serve de referência inicial para Melhor Filme.',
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
