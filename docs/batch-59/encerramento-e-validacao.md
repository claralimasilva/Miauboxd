# Fechamento dos batches — 18/12/2026

A mantenedora autorizou encerrar issues de implementação concluída que aguardam apenas validação manual. Encerrar uma issue não significa que todos os testes físicos foram realizados. Os PRs e registros originais permanecem disponíveis.

## Entregas anteriores e validações pós-release

- #33 — cache, limites, TTL, circuit breaker e indicação de dados desatualizados: PRs #34, #36, #97, #102, #114, #119 e #124. Monitorar limites e repetir testes de troca de abas/cache frio e quente conforme novos relatos.
- #101 — camada social: PRs #104, #110–#114, #117, #119, #124 e #125. Validar em contas de teste, SMTP, isolamento, backup/restauração, logout e Android/Web; não considerar testes físicos executados.
- #105 — atualizador: PRs #102 e #103, manifestos Pages e asset de release com fallback, SHA-256 e assinatura. Confirmar Pages e atualizar entre dois APKs assinados; release v1.0.58 tinha os três assets conforme docs/batch-50-checklist.md.
- #116 — comunidade: PRs #117, #119, #124 e #125; testar publicação/edição/respostas, visibilidade e média em duas contas.
- #118 — artistas, busca, recomendações e notificações: PR #119, complementado pelo #124. Entrega Android de seguidor foi relatada como bem-sucedida; demais combinações e avaliação de desempenho real continuam como smoke pós-release.
- #121 — Patinhas do Ano e premiações: PR #122, complementado pelo #127. Operação do piloto 2026: moderar indicações antes de 23/12; acompanhar abertura às 00h de Brasília em 23/12 e encerramento às 00h de 30/12; revisar apuração e publicar resultados após o fechamento. Não publicar votos individuais nem aprovar indicações sem revisão. Validar imagens e interface em Android/Web.

## Pendências ainda abertas

- #106 — fluxo OTP implementado no #107; confirmar template de cadastro com Token e ConfirmationURL no Supabase. Não afirmar que a configuração foi verificada.
- #108 — confirmar gerenciamento/revogação de apps autorizados e restante do escopo OAuth compartilhado. A expansão para os outros Miau Apps deve ser acompanhada nos respectivos repositórios.
- #123 — confirmar OpenCritic em consulta real, disponibilidade dos provedores de preço e estado de implantação/ativação dos alertas automáticos; PlatPrices removido por decisão da mantenedora, sem substituição PS5 autorizada. Não habilitar serviços sem autorização.
- #126 / #127 — CI da revisão final, merge e release; validar welcome, novos layouts, privacidade, preço, cache e notificações em Android/Web. Registrar regressões novas como issues específicas.

Nenhuma validação manual foi simulada. Não alterar configurações de produção nem mesclar PR apenas para fechar uma issue.
