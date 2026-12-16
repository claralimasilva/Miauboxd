# Batch 49 — Recuperação de pendências anteriores

**Em implementação — NÃO MESCLAR por enquanto.** Atualizador Android implementado; auditoria das pendências em andamento.

## Checklist de acompanhamento
Revisar implementação existente antes de alterar código. Itens abaixo são candidatos à auditoria, não confirmação de ausência.

- [ ] **Prioridade alta — #105:** corrigir a detecção de novos releases e o download/instalação de APK pelo botão Verificar atualizações nos Ajustes; validar atualização real no Android sem sair do aplicativo.
- [ ] Batch 32: disponibilidade regional, PS Plus e Game Pass; verificar fontes e limitações.
- [ ] Batches 33/35/36: benchmarks de RAM, CPU, inicialização, cache e navegação em aparelho.
- [ ] Batch 39: widgets, tamanhos, launcher e atualização de estado.
- [ ] Batch 41: raridade Steam, troféus PSN e sincronização incremental com contas reais.
- [ ] Batch 43: tendências, metadados, fontes alternativas e deduplicação entre provedores.
- [ ] Batch 44: importação ZIP, OAuth, Trakt, coleções e metas; confirmar viabilidade antes de implementar.
- [ ] Batch 45: autenticação, backup e conflitos entre dispositivos.
- [ ] Batches 46–48: cache vencido, limites por plano, índice de atividades, validações e bugs remanescentes.
- [ ] Revisar issues #2, #3, #4, #5, #6, #7, #11, #21, #23 e #33; fechar apenas critérios efetivamente validados.
- [ ] Testes de regressão e validação Android.

Batch 48 mesclado. Integração da main preserva os ajustes e o novo atualizador. CI anterior aprovado; revalidar após integração e testar em aparelho.

## Auditoria inicial do código integrado

| Área | Evidência existente | Pendência real / validação |
| --- | --- | --- |
| Disponibilidade | `lib/work_availability.dart`, testes de região e anime | TMDB por país, RAWG lojas e AniList; PS Plus/Game Pass não confirmados por fontes confiáveis, não inferir assinatura a partir da loja. |
| Desempenho | `lib/miau_dev.dart`, `benchmark_history.dart`, testes | Medições reais no Android. |
| Widgets | `lib/home_widgets.dart`, `test/home_widgets_test.dart` | Validar launcher e atualização de estado em aparelho. |
| Jogos | `lib/steam.dart`, `lib/playstation.dart`, testes de raridade e sincronização incremental | Validar contas reais e mapeamento de troféus. |
| Descoberta e identidade | `lib/catalog_screen.dart`, `lib/library_identity.dart`, testes de tendências | IDs externos são a base de deduplicação; validar correspondências entre fontes sem fundir plataformas. |
| Importação e organização | `lib/portable_library.dart`, `backup_panel.dart`, `collections_page.dart`, testes | Trakt JSON e CSV existentes; ZIP e OAuth não confirmados; episódios Trakt sem mapeamento não são inventados. |
| Nuvem | `lib/cloud_backup.dart`, testes de merge e backup | Autenticação e conflito entre aparelhos reais. |
| Cache e índice | `lib/api_cache.dart`, `library_activity_index.dart`, testes | Cache persistente, fallback vencido, orçamento configurável e índice existentes. Corrigida leitura de Retry-After em segundos ou data HTTP, inclusive acima de 24h, e remoção de chaves de API independentemente de capitalização. Novos testes aguardam CI. |

Issues permanecem abertas enquanto seus critérios práticos não forem validados.
