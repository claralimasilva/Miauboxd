// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'price_alerts.dart' show priceAlertsEnabled;
import 'profile_faq_content.dart';

IconData _sectionIcon(String id) => switch (id) {
  'home' => Icons.home_outlined,
  'discover' => Icons.explore_outlined,
  'list' => Icons.bookmark_border_rounded,
  'diary' => Icons.calendar_today_outlined,
  'profile' => Icons.person_outline_rounded,
  'search' => Icons.search_rounded,
  'works' => Icons.movie_outlined,
  'episodes' => Icons.live_tv_rounded,
  'games' => Icons.sports_esports_outlined,
  'community' => Icons.article_outlined,
  'notifications' => Icons.notifications_none_rounded,
  'sharing' => Icons.share_outlined,
  'settings' => Icons.settings_outlined,
  'account' => Icons.cloud_outlined,
  'integrations' => Icons.extension_outlined,
  'awards' => Icons.emoji_events_outlined,
  _ => Icons.help_outline_rounded,
};

String _normalize(String text) {
  var value = text.toLowerCase();
  const replacements = {
    'áàãâä': 'a',
    'éèêë': 'e',
    'íìîï': 'i',
    'óòõôö': 'o',
    'úùûü': 'u',
    'ç': 'c',
  };
  for (final entry in replacements.entries) {
    value = value.replaceAll(RegExp('[${entry.key}]'), entry.value);
  }
  return value.trim();
}

List<ProfileFaqQuestion> _available(ProfileFaqSection section) => [
  for (final question in section.questions)
    if (!question.priceFeature || priceAlertsEnabled) question,
];

/// Offline help. Opening or searching never calls a catalog or account API.
class ProfileFaqPage extends StatefulWidget {
  const ProfileFaqPage({super.key});

  @override
  State<ProfileFaqPage> createState() => _ProfileFaqPageState();
}

class _ProfileFaqPageState extends State<ProfileFaqPage> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(ProfileFaqSection section, ProfileFaqQuestion question) {
    final searchable = _normalize(
      '${section.title} ${section.subtitle} ${question.question} ${question.answer}',
    );
    return _normalize(_query).split(RegExp(r'\s+')).every(searchable.contains);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final searching = _query.trim().isNotEmpty;
    final results = [
      for (final section in profileFaqSections)
        for (final question in _available(section))
          if (searching && _matches(section, question))
            (section: section, question: question),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Perguntas frequentes')),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Como usar o Miauboxd',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  const Text('Escolha uma tela ou procure uma funcionalidade.'),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _search,
                    textInputAction: TextInputAction.search,
                    onChanged: (value) => setState(() => _query = value),
                    decoration: InputDecoration(
                      hintText: 'Buscar no FAQ',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: searching
                          ? IconButton(
                              tooltip: 'Limpar busca',
                              onPressed: () {
                                _search.clear();
                                setState(() => _query = '');
                              },
                              icon: const Icon(Icons.close_rounded),
                            )
                          : null,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: searching
                  ? ListView(
                      key: const ValueKey('faq-search-results'),
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            '${results.length} perguntas encontradas',
                            style: theme.textTheme.labelLarge,
                          ),
                        ),
                        if (results.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(16),
                            child: Text(
                              'Nenhuma pergunta encontrada. Tente outro termo.',
                            ),
                          ),
                        for (final result in results)
                          _FaqItem(
                            key: ValueKey(
                              'search:${result.section.id}:${result.question.question}',
                            ),
                            question: result.question,
                            category: result.section.title,
                          ),
                      ],
                    )
                  : ListView.builder(
                      key: const ValueKey('faq-categories'),
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      itemCount: profileFaqSections.length,
                      itemBuilder: (context, index) {
                        final section = profileFaqSections[index];
                        final shape = RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        );
                        return Card(
                          key: ValueKey('faq-category:${section.id}'),
                          margin: const EdgeInsets.only(bottom: 8),
                          clipBehavior: Clip.antiAlias,
                          shape: shape,
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            leading: CircleAvatar(
                              backgroundColor:
                                  theme.colorScheme.secondaryContainer,
                              foregroundColor:
                                  theme.colorScheme.onSecondaryContainer,
                              child: Icon(_sectionIcon(section.id)),
                            ),
                            title: Text(
                              section.title,
                              style: theme.textTheme.titleMedium,
                            ),
                            subtitle: Text(
                              '${section.subtitle}\n${_available(section).length} perguntas',
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () {
                              FocusScope.of(context).unfocus();
                              Navigator.of(context).push<void>(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      _FaqSectionPage(section: section),
                                ),
                              );
                            },
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FaqSectionPage extends StatelessWidget {
  const _FaqSectionPage({required this.section});
  final ProfileFaqSection section;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(section.title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                section.subtitle,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
            for (final question in _available(section))
              _FaqItem(key: ValueKey(question.question), question: question),
          ],
        ),
      ),
    );
  }
}

class _FaqItem extends StatelessWidget {
  const _FaqItem({super.key, required this.question, this.category});
  final ProfileFaqQuestion question;
  final String? category;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      shape: shape,
      child: ExpansionTile(
        key: PageStorageKey(question.question),
        shape: shape,
        collapsedShape: shape,
        title: Text(question.question, style: theme.textTheme.titleSmall),
        subtitle: category == null ? null : Text(category!),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Text(question.answer, style: theme.textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
