# Arquitetura do Miauboxd

## Limites e responsabilidades

| Camada | Módulos | Responsabilidade |
| --- | --- | --- |
| Domínio | `library.dart`, `library_records.dart`, `library_episode_progress.dart`, `library_activity.dart`, `library_playtime.dart`, `library_identity.dart` | Entidades, progresso, histórico, horas e identidade entre catálogos. |
| Casos de uso | `library_mutations.dart` | Transformações de obras sem Flutter, SQLite ou rede. |
| Serialização | `library_codec.dart` | Representação JSON compatível com backups existentes. |
| Persistência | `library_repository.dart`, `library_store.dart`, `library_schema.dart`, `library_activity_index.dart` | Seleção de backend, fila de escrita, migrações, projeção relacional de atividades. |
| Integrações | `api_cache.dart`, `integration_http.dart`, módulos de catálogo, Steam, PSN, IGDB e nuvem | Transporte público/privado, limites e protocolos específicos. |
| Apresentação | `library_screen.dart`, `library_pages.dart`, `library_settings_page.dart`, `library_cards.dart`, `library_diary.dart`, `library_browser.dart` | Estado visual, navegação e composição das páginas. |
| Coordenação | `library_persistence_actions.dart`, `library_work_actions.dart`, `library_activity_actions.dart`, `library_episode_actions.dart`, `library_game_actions.dart`, `library_sync.dart` | Diálogos, comandos da interface, persistência e efeitos colaterais. |

A tela mantém o ciclo de vida e a navegação, incluindo a rota de edição de obra compatível com o PR #98. As extensões de apresentação permanecem partes da biblioteca Dart principal; os casos de uso e a persistência são módulos independentes, sem dependência de widgets.

## Invariantes

- Os métodos públicos de MediaEntry e o formato JSON permanecem compatíveis.
- SQLite v2 mantém a representação JSON canônica e o índice de atividades atualizado na mesma transação.
- A camada de persistência não aciona a interface, notificações ou rede. Um erro de escrita SQLite nunca é convertido em escrita no armazenamento legado.
- A confirmação visual, atualização dos widgets e sincronização automática ficam nos coordenadores.
- As estatísticas usam o índice de atividades quando a revisão do snapshot coincide; se necessário, usam o cálculo em memória.
- As credenciais e respostas privadas não entram no cache compartilhado de catálogos.

## Validação

Os testes existentes de episódios, jogos, serialização, migração e estatísticas continuam como contratos. Os novos testes de `library_mutations_test.dart` cobrem transformações imutáveis, atualização de metadados e o limite do repositório.

A migração física no Android, a auditoria das dependências, a medição de tamanho do APK e os benchmarks precisam ser verificados separadamente. Não foi feita uma migração destrutiva para normalizar todos os campos ou uma reescrita para outro framework de gerenciamento de estado.

## Contratos reforçados no Batch 50

- Backup JSON e CSV compartilham validação de registros antes de instanciar progresso importado; SQLite v2 permanece compatível, cache descartável separado.
- Consultas do catálogo mantêm cache persistente, cooldown e orçamento por instalação; respostas privadas não são compartilhadas, resultados vencidos são identificados e solicitações em andamento isoladas por cliente.
- Conta Miau usa sessão segura, ID de proprietário fixado durante a operação e revisão otimista do backup; o servidor mantém RLS por proprietário. Nenhum dado é disponibilizado à futura camada social por meio da tabela de backups.
- Atualização usa manifestos estáticos, SHA-256 e verificação nativa de assinatura. O CI valida Dart e, para alterações Android, compila APK debug sem publicar.
- Métricas de desempenho são diagnósticos locais e não equivalem a medições comparativas em aparelho.

## Camada social — Batch 51

A Conta Miau continua opcional. `miau_auth_dialog.dart` concentra os formulários de autenticação e `cloud_backup_panel.dart` coordena o primeiro backup. `library_codec.dart` preserva flags de privacidade por obra e episódio no JSON/SQLite. `social_library.dart` e `social_review_projection.dart` geram projeções mínimas, com versão local e cursor por conta. O Supabase utiliza as tabelas `miauboxd_social_*` e helpers privados com RLS; nunca usa os backups para disponibilizar conteúdo de terceiros. Reações, menções, denúncias e notificações têm contratos e limites específicos. `discover_friends.dart` usa prévia limitada, sem persistir conteúdo de terceiros. A documentação operacional está em `docs/social-moderation.md`, `docs/social-retention.md` e `docs/miau-auth-recovery.md`. Benchmarks dedicados dispensados; validação REST/Android e SMTP real separada.
