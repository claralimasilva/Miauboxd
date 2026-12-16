# Batch 50 — Auditoria geral e estabilidade

**Escopo de implementação finalizado. Aguardar os checks do HEAD e revisar os relatórios antes de mesclar.**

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

Batches 48 e 49 mesclados; branch integrada.

## Etapa 1 — base integrada e segurança de dados

- Batch 49 mesclado, branch do Batch 50 integrada com os 119 commits da main.
- Revisão de LibraryBackup, CSV, ZIP, CacheStore, SQLite schema/índice, Conta Miau, atualizador, compartilhamento temporário e workflows.
- Backup e CSV agora compartilham validação integral dos registros; limite de 100.000 episódios assistidos antes de construir conjuntos de dados importados. Sem mudança de schema, migração destrutiva ou alteração automática dos dados existentes.
- Cache SQLite expurga excedentes com DELETE único por namespace, preservando LRU de episódios; regressão cobre expurgo múltiplo e isolamento. Não é medição de ganho de desempenho em aparelho.
- Evidência Batch 49: testes de identidade/importação passaram no run 49685833780. test/library_store_test.dart contém equivalência de estatísticas canônicas/indexadas e rejeição de revisões vencidas.
- Pendente: CI deste HEAD, auditoria de dependências resolvidas/licenças, cache offline e limites, segurança da nuvem, atualização Pages, benchmarks em Android, acessibilidade e documentação de release. Não declarar medições ou testes em aparelho realizados.

## Etapa 2 — desempenho e dependências

- Ordenação por atividade agora percorre cada histórico uma vez por consulta, em vez de percorrer novamente a cada comparação do sort; evita materialização de lista de datas e repetição de lowercase. Chaves de ordenação por progresso calculadas uma vez. Empates preservados por título e ID.
- Índice do Diário não mantém uma segunda lista de referências para cada histórico: lê registros canônicos e corrige edição de data/registro sem alteração na quantidade de atividades. Testes cobrem alteração de mesmo comprimento, ordenação, Steam/PSN, empates e registros vazios.
- Inventário de dependências diretas revisado no pubspec: persistência (shared_preferences, sqflite, secure storage), rede (http), imagens, metadados, integração Android, tipografia/ícones, ZIP (archive) e testes. Não atualizar em massa. CI exporta árvore de dependências resolvida e lockfile como artefato auditável; análise de licenças transitivas e vulnerabilidades ainda pendente. Não presumir ausência de CVEs.
- Métricas RAM, CPU, FPS estimado, startup e navegação já presentes em Miau Dev; comparação exige dispositivo e builds equivalentes. Não atribuir ganho percentual sem benchmark.

## Etapa 3 — Conta Miau e sincronização privada

- CI da etapa 2 aprovado no run 49687742670. Consulta somente de metadados SQL em miau-apps confirmou RLS habilitada em public.miau_backups, grants SELECT/INSERT/UPDATE/DELETE apenas authenticated entre os papéis verificados, políticas de proprietário por auth.uid() em todas as operações e WITH CHECK no UPDATE. Trigger revision incrementa automaticamente; nenhuma alteração no Supabase nem leitura de conteúdo privado.
- Sessão local inválida deixa de ser tratada como conectada; tokens vazios e ID inválido são rejeitados. Renovação verifica conta e token original antes de persistir resposta; não restaura sessão que saiu durante a requisição. Operações de backup usam ID capturado e verificam conta esperada entre etapas.
- Restauração manual confirma que a biblioteca não mudou enquanto o diálogo estava aberto. Mesclagem verifica novamente antes de aplicar ao aparelho após envio. Testes simulam sessão inválida, troca de conta e logout durante refresh.
- Batch 51 deve usar tabelas sociais distintas e políticas próprias; não conceder acesso público a miau_backups. Ainda faltam testes RLS com duas contas reais, revisão de licenças, offline, notificações, benchmarks e CI desta etapa. Referências: https://supabase.com/docs/guides/database/postgres/row-level-security e https://supabase.com/docs/guides/auth/sessions .

## Etapa 4 — offline e APIs

- Cache preserva parâmetros repetidos de consulta, não persiste respostas marcadas private/no-store ou com Set-Cookie, e amplia exclusão de requisições com credenciais. Deduplicação de requisições em curso limitada ao mesmo cliente para impedir cancelamento cruzado de transportes; cache persistente continua compartilhado.
- Cooldown nunca é encurtado por resposta concorrente; resposta HTTP 200 com erro de quota explícito usa dados vencidos se disponíveis. Fila mede intervalos com relógio monotônico. Indicador do Descobrir informa data do cache mais antigo utilizado nesta sessão. Testes de colisão, política de cache e quota adicionados.
- Limites locais configuráveis já existem e não garantem quota global da chave. CI do novo HEAD e teste de retorno à aba em aparelho pendentes.

## Etapa 5 — integrações Android

- Release estável v1.0.58 consultada no GitHub: APK, SHA-256 e version.json presentes. Publicação Pages não confirmada. #105 permanece aberta até confirmar disponibilidade do manifesto e CI.
- Atualizador impede downloads concorrentes no mesmo processo, valida comprimento declarado/recebido, cancela antes de abrir arquivo ou quando diálogo é descartado, preserva erro original durante limpeza; assinatura e SHA-256 continuam obrigatórios. Testes simulam cancelamento inicial e download concorrente.
- Widgets limitam fila de imagens a 16, aplicam espera de cinco minutos em falhas (máximo 100 registros), escrevem PNG de forma atômica, fecham conexão HTTP e não seguem redirects para destinos desconhecidos. Imagem indisponível mantém fallback. Lembretes persistem configuração antes de cancelar alarmes antigos e tentam rearmar horários vencidos/ausentes quando configuração é republicada.
- Compartilhamento nativo revisado: limpeza temporária por prefixo e idade já existe. Sem mudanças no layout de cards. Kotlin requer build Android; entrega física de alarmes e launcher não foi testada. CI Dart pendente.

## Etapa 6 — interface e acessibilidade

- Temas de alto contraste seguindo preferência do sistema, mantendo paletas e fontes existentes; navegação inferior usa ícones e rótulos semânticos em telas estreitas ou texto ampliado, evitando sobreposição. Layout normal preservado.
- Gatinhos de emoção se reorganizam em duas colunas com texto ampliado (uma quando extremamente estreito); notas de leitura quebram linha em cards pequenos; botão de temporadas passa a ter alvo de 48 dp; diálogo de autenticação permite rolagem e autofill.
- Testes cobrem contraste do par primary/onPrimary em todas as paletas, navegação compacta, emoções ampliadas e estrelas em largura reduzida. Não equivale a auditoria completa de contraste de cada asset ou validação TalkBack em aparelho.

## Etapa 7 — dependências e licenças

- Artefato dependency-audit do CI 49687742670 baixado e inspecionado: 115 dependências resolvidas, incluindo SDK e transitivas. Nenhuma atualização indiscriminada. Fredoka/Nunito possuem arquivos OFL no repositório; UIcons tem atribuição existente no README e Ajustes.
- CI agora gera inventário de arquivos de licença com hash e texto e consulta advisories OSV por versão exata de cada pacote hospedado; distingue ausência de aviso conhecido, scan indisponível e SDK fora de escopo. Três testes Python cobrem resposta, falha e versão exata. Consulta não bloqueia por indisponibilidade externa e não declara ausência de vulnerabilidades.
- Tela de licenças de código aberto integrada em Sobre e manutenção. README e CI documentam créditos, relatórios e limites. Resultado OSV do novo CI ainda pendente; licenças transitivas precisam de revisão humana e auditoria Gradle/SDK separada.

## Etapa final — revisão e entrega

- README, arquitetura, CI, créditos e referências de screenshots revisados. Os quatro PNGs existentes no repositório não foram substituídos por capturas fictícias.
- CI acrescenta job Android nativo condicional, sem secrets de release: bootstrap, dependências, compilação debug, verificação do WAV original e artefato de tamanho/hash. Workflow de release executa todos os testes Python antes de assinar. Gates Dart e assinatura mantidos.
- Teste existente test/discover_skeleton_test.dart valida retorno à aba sem novas requisições; teste api_cache_test.dart cobre quota, cooldown e fallback. Issue #33 pode ser encerrada após CI aprovado; #105 depende de checks e confirmação dos manifestos, com validação física dispensada como condição de encerramento pela mantenedora. #101 fica para Batch 51.
- Assets da release v1.0.58 confirmados pela API do GitHub; tentativa de acesso ao Pages e ao asset por HTTP não foi verificável neste ambiente. Não declarar endpoints operacionais sem evidência.
- As implementações das oito etapas anteriores estão no PR. Não há medição real de RAM/CPU/FPS, comparação de tamanho release, screenshots novas ou teste Android em aparelho. Auditoria OSV do HEAD e revisão dos avisos/licenças, checks e compilação Android pendentes. Sem mudanças no Supabase, sem iniciar Batch 51.
