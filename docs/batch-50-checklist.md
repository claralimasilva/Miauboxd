# Batch 50 — Auditoria geral e estabilidade

**PR de planejamento — NÃO MESCLAR por enquanto.** Nenhuma funcionalidade implementada. Este PR existe para acompanhar a checklist.

## Checklist de acompanhamento
- [ ] Auditoria de código, dependências, licenças e segurança.
- [ ] Medir RAM, CPU, FPS estimado, inicialização, cache e tamanho do APK; comparar benchmarks.
- [ ] Otimizar gargalos comprovados sem regressões.
- [ ] Validar SQLite, migrações, backup, restauração e conflitos de sincronização.
- [ ] Validar funcionamento offline, erros de API, retry e limites.
- [ ] Revisar notificações, lembretes, widgets, atualizador e compartilhamento nativo.
- [ ] Revisão visual e acessibilidade: claro/escuro, texto ampliado, contraste, telas estreitas.
- [ ] Revisar README, arquitetura, screenshots e créditos.
- [ ] Revisar workflows, testes unitários, widgets, integração e build APK.
- [ ] Validar versão estável em Android e fechar issues com evidências.

Dependência: batches 48 e 49 concluídos. Atualizar branch com main antes de implementar.

## Etapa 1 — base integrada e segurança de dados

- Batch 49 mesclado, branch do Batch 50 integrada com os 119 commits da main.
- Revisão de LibraryBackup, CSV, ZIP, CacheStore, SQLite schema/índice, Conta Miau, atualizador, compartilhamento temporário e workflows.
- Backup e CSV agora compartilham validação integral dos registros; limite de 100.000 episódios assistidos antes de construir conjuntos de dados importados. Sem mudança de schema, migração destrutiva ou alteração automática dos dados existentes.
- Cache SQLite expurga excedentes com DELETE único por namespace, preservando LRU de episódios; regressão cobre expurgo múltiplo e isolamento. Não é medição de ganho de desempenho em aparelho.
- Evidência Batch 49: testes de identidade/importação passaram no run 49685833780. test/library_store_test.dart contém equivalência de estatísticas canônicas/indexadas e rejeição de revisões vencidas.
- Pendente: CI deste HEAD, auditoria de dependências resolvidas/licenças, cache offline e limites, segurança da nuvem, atualização Pages, benchmarks em Android, acessibilidade e documentação de release. Não declarar medições ou testes em aparelho realizados.
