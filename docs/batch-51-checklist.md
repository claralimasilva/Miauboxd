# Batch 51 — Miauboxd Social

**PR de planejamento — NÃO MESCLAR por enquanto.** Nenhuma funcionalidade implementada. Este PR existe para acompanhar a checklist.

## Checklist de acompanhamento
Escopo detalhado e critérios de aceite: #101.

- [ ] 51.1 — Conta Miau, perfil online opt-in, username, avatar, biografia, busca e compartilhamento de perfil; tabelas independentes no Supabase.
- [ ] 51.2 — Seguir/deixar de seguir, solicitações, seguidores, privacidade granular e bloqueios.
- [ ] 51.3 — Área Amigos, feed paginado, biblioteca autorizada, progresso e atividades, fila offline idempotente, reconciliação de edições/exclusões/Desfazer e antisspoiler.
- [ ] 51.4 — Curtidas, comentários, denúncias, moderação mínima e notificações opcionais; avaliar push separadamente.
- [ ] 51.5 — RLS, grants, isolamento de contas, testes de privacidade e bloqueios, quotas, desempenho, integração entre contas, CI e validação Android.
- [ ] Documentar migrações, rollback, privacidade e exclusão dos dados sociais.

Dependências: batches 48–50 concluídos; preservar SQLite e backup privado. Sem publicação automática; perfil privado por padrão; app offline sem login continua funcional. Não ativar infraestrutura em produção durante planejamento.
