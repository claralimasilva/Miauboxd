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

## Deduplicação e investigação — segunda etapa

- IDs conhecidos normalizados por provedor; conflitos de IDs do mesmo provedor bloqueiam união, bem como Steam versus PlayStation. Resultados de descoberta retêm aliases sem mudar ID principal ou fundir histórico pessoal. Importação usa as mesmas proteções; título/ano apenas quando pelo menos um registro não tem ID verificável e nunca para jogos. Trakt mantém seu ID e TVmaze incorpora IMDb já disponível na busca. Testes novos aguardam CI.
- Letterboxd: [exportação oficial](https://letterboxd.com/user/exportdata/) gera ZIP de CSVs, incluindo dados excluídos. Implementação futura deve aceitar apenas arquivos esperados (watched, watchlist, ratings, diary, reviews), não extrair caminhos para disco, limitar tamanho comprimido/descomprimido e entradas, ignorar conteúdo excluído, consolidar notas e diário sem perder reassistidas, mostrar prévia e exigir confirmação. API [por solicitação](https://letterboxd.com/api-beta/access/); não depende dela para ZIP.
- Trakt: [política de uso](https://developer.trakt.tv/docs/api-use-policy) recomenda exportação para importações pontuais; [OAuth PKCE](https://developer.trakt.tv/docs/pkce) evita segredo no APK. [Cadastro de app](https://developer.trakt.tv/docs/create-an-app) requer Client ID de produção e redirect HTTPS controlado para login público. Importação JSON existente; OAuth e ZIP ainda não implementados nesta etapa.
- Game Pass: [catálogo oficial BR](https://www.xbox.com/pt-BR/xbox-game-pass/games) e [endpoints internos pesquisados pela comunidade](https://github.com/NikkelM/Game-Pass-API). Não foi confirmada API pública estável/documentada de catálogo para terceiros. [API de direitos Microsoft](https://learn.microsoft.com/pt-br/gaming/gdk/docs/store/commerce/service-to-service/xstore-detecting-game-pass?view=gdk-2510) é voltada a publishers autorizados, não substitui catálogo. Futuro adaptador deve usar IDs Microsoft, região e plano, cache e fonte/data; tratar indisponibilidade como desconhecida.
- PS Plus: [catálogo oficial BR](https://www.playstation.com/pt-br/ps-plus/games/); não foi confirmada API pública documentada para associação de obras ao catálogo. Diferenciar jogos mensais, catálogo Extra/Deluxe e clássicos; integração de troféus PSN não prova assinatura. Não inferir disponibilidade por nome, loja, troféus ou biblioteca. Sem scraping não autorizado nem integração automática nesta etapa.
- Manter issues de validação Android e contas reais abertas; funcionalidade existente não equivale a teste de aceite.

## Importação ZIP — terceira etapa

- Implementação Letterboxd ZIP em Ajustes, com prévia e política de conflitos existentes. Leitura isolada da UI, validação CRC e limites de arquivo/expansão/entradas/linhas, sem extração em disco; apenas CSVs conhecidos da raiz. Dados excluídos não são importados. Diário, listas para assistir, filmes vistos, notas e resenhas consolidados; última resenha por obra (limite do modelo local). Coleções personalizadas, OAuth e tags não incluídos. Testes de consolidação e arquivo inválido adicionados. CI ainda precisa passar.
- Links do diário e das resenhas identificam registros, não filmes: agrupar por título/ano com correspondência única no catálogo exportado; não usar link de log como link da obra. Referência: https://www.feadin.eu/en/posts/letterboxd_i_love_you_but_we_need_to_talk_about_your_exports/ .
