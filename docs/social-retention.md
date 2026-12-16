# Retenção social

Execute o script hospedado após 51.5a como operador autorizado. Job diário às 07:15 no fuso do pg_cron; lote máximo de 1000 por grupo. Remove apenas atividades e notificações expiradas, denúncias decididas antigas e contadores expirados. Não toca nos backups, contas, avaliações atuais nem denúncias pendentes.

Monitoramento: Integrations → Cron → miauboxd-social-retention-daily. Para desativar: `select cron.unschedule('miauboxd-social-retention-daily');` Não remova a extensão compartilhada. CI PostgreSQL testa a função, não o agendador hospedado.

Implantação verificada: job ativo, fuso GMT, 07:15 GMT (04:15 em Fortaleza). Teste manual da função bem-sucedido, com zero itens expirados. Primeira execução automática ainda não observada.
