// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Local help: available offline and without a Miau account.
class ProfileFaqPage extends StatelessWidget {
  const ProfileFaqPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Perguntas frequentes')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text('Como usar o Miauboxd', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          const Text('Dicas para registrar e compartilhar suas obras.'),
          const SizedBox(height: 20),
          Text('Diário e atividades', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          const _FaqItem(
            icon: Icons.calendar_today_outlined,
            question: 'Como corrijo a data em que assisti ou joguei?',
            answer:
                '1. Abra Diário e selecione Histórico.\n'
                '2. Toque nos três pontinhos da atividade.\n'
                '3. Escolha Editar atividade e depois Corrigir data.\n'
                '4. Selecione a data em que realmente assistiu ou jogou.\n\n'
                'A alteração é salva no Diário e mantém o episódio, a duração e o progresso da obra.',
          ),
          const _FaqItem(
            icon: Icons.schedule_rounded,
            question: 'Posso corrigir a duração de uma atividade?',
            answer:
                'No Diário, abra os três pontinhos do registro e escolha '
                'Editar atividade > Registrar duração.',
          ),
          const _FaqItem(
            icon: Icons.delete_outline_rounded,
            question: 'Excluir um registro altera meu progresso?',
            answer:
                'Não. Ao escolher Editar atividade > Excluir registro, '
                'o registro sai do Diário e das estatísticas, mas o progresso '
                'da obra é mantido.',
          ),
          const SizedBox(height: 20),
          Text('Compartilhamento', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          const _FaqItem(
            icon: Icons.share_outlined,
            question: 'Como compartilho a data verdadeira de uma atividade?',
            answer:
                'Abra Diário > Histórico, toque nos três pontinhos do '
                'registro e escolha Compartilhar atividade. O card usa a data '
                'daquele registro, inclusive se você a corrigiu. Mantenha '
                'Incluir data da atividade ativado para exibi-la.',
          ),
          const _FaqItem(
            icon: Icons.edit_calendar_outlined,
            question: 'Posso mudar a data apenas no card?',
            answer:
                'Sim. Na tela de compartilhamento, escolha Alterar data '
                'do card (ou Escolher data, se não houver uma data registrada). '
                'Isso não altera o Diário. Para voltar à data original do registro, '
                'toque em Usar data do histórico, quando disponível.',
          ),
          const _FaqItem(
            icon: Icons.visibility_off_outlined,
            question: 'Como compartilho sem mostrar a data?',
            answer:
                'Na tela do card, desative Incluir data da atividade. '
                'A data permanece salva no Diário.',
          ),
        ],
      ),
    );
  }
}

class _FaqItem extends StatelessWidget {
  const _FaqItem({
    required this.icon,
    required this.question,
    required this.answer,
  });

  final IconData icon;
  final String question;
  final String answer;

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
        key: PageStorageKey(question),
        shape: shape,
        collapsedShape: shape,
        leading: Icon(icon, color: theme.colorScheme.primary),
        title: Text(question, style: theme.textTheme.titleSmall),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Text(answer, style: theme.textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
