# Batch 54 — Miauboxd Web/PWA

Objetivo: disponibilizar a versão instalável no navegador (inclusive iOS/iPadOS), com a mesma base Flutter, identidade visual e funcionalidades do APK sempre que a plataforma permitir. Não criar novo Supabase nem duplicar o domínio de negócio. Preservar o APK, dados e credenciais existentes.

## 54.1 — Base web e persistência
- [ ] Inventariar código dart:io, MethodChannel, dependências nativas, SQLite, armazenamento seguro, arquivos, compartilhamento e notificações; usar adaptadores condicionais.
- [ ] Gerar infraestrutura Flutter web e armazenamento transacional compatível com navegador (avaliar SQLite WASM/IndexedDB); preservar CRUD, histórico, migrações, importação/exportação e modo offline.
- [ ] Testar reload, múltiplas abas, persistência, quota, recuperação e isolamento de dados; não migrar dados Android automaticamente.
- [ ] Build web e Android independentes no CI.

## 54.2 — Interface
- [ ] Manter temas Miau claro/escuro/neutro, ícones, skeletons e fluxo welcome.
- [ ] Layout adaptativo real, não uma tela de celular esticada: mobile mantém a navegação inferior; tablet usa NavigationRail quando houver espaço; desktop usa sidebar persistente com Início, Descobrir, Lista, Diário, Perfil e Ajustes.
- [ ] Desktop: busca global no topo, grades de pôsteres com colunas conforme largura, filtros laterais/recolhíveis e painéis de detalhes de obra mais largos, com capa e informações lado a lado. Evitar largura excessiva de texto.
- [ ] Preservar filtros, seleção, cache e posição de rolagem ao redimensionar e trocar de layout; reaproveitar lógica e componentes da versão mobile.
- [ ] Validar larguras representativas (360, 768, 1024, 1440 e 1920 px), janelas estreitas, teclado, foco, mouse, toque, safe areas iOS e navegação voltar do navegador. Breakpoints definidos pela área útil, não pelo sistema operacional.

## 54.3 — Conta Miau
- [ ] Reaproveitar Supabase miau-apps e portal existente; registrar cliente público web e callback HTTPS próprios se necessários, sem reutilizar o cliente Android.
- [ ] Google, e-mail/senha, confirmação OTP, recuperação, login opcional, sessão persistente, logout/reset, backup e restauração.
- [ ] Validar PKCE/state, expiração, revogação, isolamento, conflitos, exclusões e dados offline. Não expor segredos ou credenciais em URLs/bundle.

## 54.4 — Paridade de funções
- [ ] Matriz APK x web: catálogo, busca, filtros, episódios, filmes, animes, jogos, diário, coleções, avaliações, emoções, favoritos, metas, estatísticas, perfis, seguidores, notificações sociais e obras ocultas.
- [ ] Adaptar compartilhamento de cards, ZIP/CSV/PDF e links para obras/perfis; links devem abrir destino correto no web app e respeitar permissões.
- [ ] Testar APIs e CORS (TMDB, OMDb, AniList/Jikan, RAWG, IGDB/HLTB, Steam, PSN); proxy servidor mínimo quando necessário, autenticação/quotas, sem expor credenciais ou contornar restrições. Documentar integrações sem equivalência segura.
- [ ] Preservar cache limitado, deduplicação de consultas, privacidade e performance.

## 54.5 — PWA
- [ ] Manifesto, ícones maskable e Apple touch icon, standalone, HTTPS, instruções de instalação para Safari iOS e prompt nativo quando disponível.
- [ ] Cache do shell e assets estáticos, estratégia de atualização versionada, offline sem armazenar respostas autenticadas em cache compartilhado.
- [ ] Aviso discreto de instalação nos ajustes; atualização web sem baixar APK.

## 54.6 — Notificações
- [ ] Web Push com opt-in, service worker, VAPID no servidor, armazenamento de inscrições por usuário/dispositivo e remoção no logout; testar suporte em PWA instalado no iOS.
- [ ] Notificações de episódios, atividades sociais e lembretes com abertura da obra/perfil; documentar limites de entrega offline, execução em background, widgets e alarmes Android.

## 54.7 — Deploy e validação
- [ ] Publicar em GitHub Pages: https://claralimasilva.github.io/Miauboxd/ com base href /Miauboxd/; manter o portal de autenticação na Vercel. Unificar artefato de Pages com version.json e perfil/ existentes, sem concorrência entre deploys. Não publicar preview até a validação do navegador.
- [ ] CI: formatação, análise, testes Dart, build web, build Android, smoke tests de navegador; validar instalação e persistência em iPhone/Safari e desktop.
- [ ] README, link web, instruções iOS/Android, matriz de funcionalidades e changelog.
- [ ] Finalizar só após merge do Batch 53 e verificações; registrar limitações reais de plataforma, sem declarar paridade não testada.

## Progresso inicial (54.1 + início de 54.2)

- Implementado bootstrap SQLite web usando sqflite_common_ffi_web, com IndexedDB e worker gerados no build; esquema e migração reutilizados. Android mantém a fábrica existente.
- Separadas verificações de plataforma; serviços de APK/widgets/alarmes não executam no browser. Métricas nativas de RAM indisponíveis no web.
- Adicionados entrypoint web, manifesto, geração dos ícones existentes e job de CI para compilar e arquivar a prévia; não há deploy público ainda.
- Sidebar web: navegação inferior abaixo de 768 px, rail compacto a partir de 768 px, menu com rótulos a partir de 1100 px. Estado do conteúdo preservado na mudança de largura via chave estável.
- Testes de breakpoints e navegação enviados.

Status: implementação inicial, **não aprovada** até CI e smoke test de navegador. Não declarar persistência multiaba, instalação offline, autenticação web, compartilhamento de arquivos, APIs/CORS ou paridade como concluídos. SQLite web é experimental: testar concorrência, restauração, quotas e Safari antes do deploy. Para desenvolvimento local: instalar Pillow, executar `bash scripts/bootstrap-web.sh` e `flutter run -d chrome --web-port=8080`; manter a mesma origem/porta para a persistência.

## 54.2 — continuação
- Implementação inicial de cards do Início em colunas, Lista em pôsteres, Descobrir em grade e detalhes de obra com duas colunas no desktop. Validação em navegador pendente.
- Hospedagem escolhida: GitHub Pages; publicação ainda pendente.

## 54.3 — Conta Miau web (preparação)
- Reutiliza os fluxos existentes de e-mail, OTP, recuperação, backup/restauração e armazenamento de sessão, sujeitos a teste real no navegador.
- Captura o callback antes da inicialização de rotas, remove o código da URL e retoma o painel de perfil mesmo após onboarding concluído. PKCE/state e verificação de identidade continuam obrigatórios.
- OAuth web desabilitado por padrão; registrar cliente público separado em Authentication → OAuth Server (redirect exato https://claralimasilva.github.io/Miauboxd/). Build: --dart-define=MIAU_OAUTH_WEB_ENABLED=true --dart-define=MIAU_OAUTH_WEB_CLIENT_ID=<id público> somente após validação; nunca reutilizar o ID Android.
- Portal: https://github.com/claralimasilva/miau-conta/pull/8; variáveis Vercel MIAU_PORTAL_MIAUBOXD_WEB_ENABLED e MIAU_MIAUBOXD_WEB_CLIENT_ID. Manter desabilitadas até revisão e configuração real.
- GitHub Pages compartilha a mesma origem com outros projetos do usuário. Caminhos diferentes não isolam localStorage/IndexedDB; revisar risco e confiança dos sites da origem, isolamento de sessões, tokens e credenciais antes de ativar conta em produção. Um domínio próprio em Pages é alternativa sem migrar a hospedagem.
- Pendentes: registro do cliente, regras de autorização específicas, testes reais de reload/refresh, Google, backup/restauração e logout, inclusive múltiplas abas e Safari. Nenhuma mudança no Supabase em produção nesta etapa.

## Links compartilhados no navegador
- Recebe destinos públicos por query na raiz de GitHub Pages; obra/perfil usa navegação existente, com acesso ao perfil condicionado à Conta Miau e suas permissões. Destino público retido somente por aba para retorno do login. Teste real pendente.
- Portal complementar: https://github.com/claralimasilva/miau-conta/pull/9 . Publicar após o Web App.

## Proposta de catálogo centralizado (não implementada)
- Avaliar licença e cotas TMDB/OMDb/RAWG, proxy restrito a operações de catálogo permitidas, chaves em secrets de servidor, cache temporário compartilhado, rate limit global/por usuário e fallback individual. Não expor credenciais, não permitir proxy arbitrário nem misturar dados pessoais. Preservar acesso offline e integrações pessoais.

## 54.8 — Catálogo centralizado (implementação inicial, antes da publicação)
- [x] Preparar função miau-catalog com rotas de metadados TMDB, OMDb e RAWG estritamente permitidas, limites de parâmetros, autenticação, CORS restrito e resposta sem chaves.
- [x] Preparar SQL de cache privado com RLS e cotas atômicas (somente service_role); reserva por usuário (200/dia) e por provedor em cache miss. Limites piloto UTC: TMDB 4000, OMDb 800, RAWG 550 por dia. Ajustar conforme termos e tráfego real. Deduplicação em voo por instância, cache compartilhado no banco.
- [x] Integrar Catalog (pesquisa, populares, tendências, detalhes e duração) com flag MIAU_SHARED_CATALOG_ENABLED=false por padrão. Chave própria tem prioridade; não enviar chave pessoal ao proxy. Inicialmente conta autenticada necessária para catálogo compartilhado; modo local e provedores públicos seguem disponíveis sem login.
- [ ] Validar licenças e créditos: https://developer.themoviedb.org/docs/faq ; https://www.omdbapi.com/apikey.aspx ; https://rawg.io/tos_api . Revisar licença de cache/uso público e atribuição em cada tela RAWG antes de ativar.
- [ ] Revisar e executar SQL em staging, testar RLS e cotas concorrentes, configurar limpeza de cache expirado e contadores antigos. Testar edge function com JWT tradicional e OAuth server; manter verify_jwt=true. Não implantar em produção sem verificação.
- [ ] Configurar secrets no painel Supabase: MIAU_TMDB_KEY, MIAU_OMDB_KEY, MIAU_RAWG_KEY; MIAU_CATALOG_ENABLED=true somente após testes. Não colar chaves no chat, repositório ou dart-define. Ativar flag de app apenas após endpoint aprovado.
- [ ] Integrar chamadas restantes de episódios, lançamentos e disponibilidade, cache local/offline do proxy, atualização e UI das chaves opcionais, acesso de visitante com controle de abuso, métricas, atribuições e validação navegador/APK.
- [ ] Testar sucesso e falha por provedor, sem chaves, limites, concorrência, expiração, login/logout e CORS. Nenhuma configuração de produção alterada nesta etapa.

## 54.9 — Não mostrar no Descobrir
- [x] Ação ao pressionar card e nos detalhes, confirmação e desfazer.
- [x] Identificadores canônicos e aliases conhecidos, sem bloquear títulos homônimos.
- [x] Filtro de populares, tendências, lançamentos e recomendações; busca manual e biblioteca preservadas.
- [x] Ajustes → Catálogos e disponibilidade → Obras ocultas no Descobrir, com desbloqueio.
- [x] Incluído em backup Conta Miau, merge por registro e reset de conta; solicita backup automático quando habilitado.
- [ ] Validar CI, interação em Android/web, backup real e conflito entre dispositivos. Clientes antigos não conhecem a preferência; atualizar todos os dispositivos. Alias só funciona quando identificador conhecido, sem consulta adicional. Atividades de amigos não são filtradas por esta preferência.

### 54.8 — Segunda etapa
- Episódios (temporadas, detalhes e IDs externos), lançamentos, disponibilidade TMDB/JustWatch e lojas RAWG passam a aceitar catálogo compartilhado quando a flag for ativada. Chave própria mantém prioridade.
- O ApiCacheClient reutiliza o cache público existente; o POST autenticado não é armazenado. Somente resposta de metadados sinalizada pelo serviço pode entrar no cache local, sem credenciais. Testes de deduplicação e rotas acrescentados.
- Welcome e Ajustes explicam as chaves opcionais quando a flag estiver ativa.
- Projeto miau-apps confirmado ativo, sem serviço miau-catalog existente. Não há staging Miau disponível na conexão; nenhuma alteração de produção ou deploy nesta etapa. Próximos passos: validar CI, SQL e políticas em ambiente isolado, configurar secrets, ativar piloto e testar consultas reais. Visitantes sem login permanecem pendentes.

### 54.8 — Implantação controlada em produção (16/12/2026)
- Por autorização da proprietária, aplicado SQL em miau-apps via migration miauboxd_batch_54_catalog_proxy. RLS ativo, anon/authenticated sem SELECT/INSERT nem EXECUTE de reserva; service_role autorizado. Teste transacional: três tentativas com limite 2, contador final 2, rollback confirmado sem registros de teste. Advisor informa RLS sem política (intencional: acesso direto negado).
- Edge function miau-catalog publicada, versão 1, ACTIVE, verify_jwt=true. Flag MIAU_CATALOG_ENABLED não configurada pelo agente; mantém serviço desabilitado por padrão. Não houve alteração de chaves nem autenticação existente.
- Próximo: cadastrar MIAU_TMDB_KEY, MIAU_OMDB_KEY e MIAU_RAWG_KEY no painel Edge Functions Secrets, sem compartilhar valores. Validar licenças, atribuições, manutenção do cache, testes reais e flag de ativação. Acesso de visitantes e build de app seguem pendentes.

### Verificação administrativa dos secrets
- GET na função `miau-catalog`, permitido somente ao service_role com JWT verificado. Responde booleanos de presença das credenciais TMDB/OMDb/RAWG/IGDB e flag de ativação; não retorna valores e não consulta provedores. POST permanece protegido e desativado por padrão. A conexão do agente não permite listar secrets nem invocar a função com service_role, então a confirmação real depende de teste pelo painel. IGDB ainda não integrada ao proxy.

### Welcome e chaves pessoais
- Welcome reduzido a três etapas, sem formulário de API. Aviso sobre Ajustes → Catálogos e disponibilidade na primeira página. Enquanto o serviço estiver desativado, texto não promete disponibilidade de catálogo compartilhado.
- TMDB/OMDb/RAWG mantêm chaves pessoais com prioridade em novas consultas; remover a chave retorna ao catálogo compartilhado quando ativo. Configuração pessoal da IGDB preservada; proxy IGDB ainda pendente. Teste de onboarding atualizado.

### Atualização automática e visitantes
- Sem chave pessoal (por provedor), a flag de catálogo ativa seleciona automaticamente o serviço compartilhado, sem gravar segredo, sem migração destrutiva e sem exigir onboarding ou login. Chaves próprias existentes permanecem prioritárias, inclusive se apenas parte dos provedores estiver configurada.
- Visitantes não criam contas anônimas no Supabase; POST sem bearer usa somente metadados públicos, com flag separada MIAU_CATALOG_GUEST_ENABLED, limite global de 2000 chamadas/dia e até 25% do orçamento de cada provedor para misses de visitantes. O limite é coletivo e não garante disponibilidade individual sob abuso. CORS e publishable key não são autenticação; bearer presente é verificado e inválido não vira guest. Antes de liberar amplamente, validar mitigação de abuso e limites reais.
- Código preparado, ainda não implantado com acesso público. Para habilitar visitantes, revisar/testar e redeploy exclusivo de miau-catalog com verify_jwt=false (verificação de usuário no handler), ativar ambas as flags de servidor e habilitar MIAU_SHARED_CATALOG_ENABLED na build de release somente após testes de APIs. Nenhuma outra Edge Function ou RLS é alterada. IGDB compartilhada ainda pendente.

### Controle de consultas e revisão de chamadas
- Limites compartilhados locais por instalação e dia UTC: 35 visitante, 150 com conta. Cache local fresco não consome chamadas. Servidor: 150 por usuário/dia, visitantes 500/dia coletivamente e 15/min; misses de visitantes até 10% do limite diário de cada provedor. Limites globais: TMDB 4000/dia e 45/min, OMDb 800/dia e 12/min, RAWG 550/dia e 10/min. Limites são conservadores, não garantem ausência de bloqueio; cotas reais e termos devem ser conferidos antes da ativação. Contadores atômicos por janela via RPC existente, sem novos acessos públicos. Limpeza dos contadores e cache expirado ainda precisa ser agendada.
- Descobrir: carregamento inicial apenas ao ficar visível; debounce 900 ms; evita repetir consulta em andamento; filtro de streaming consulta até 12 novos itens por acionamento (2 workers), mantém memo até 24h, máximo 120 registros, cancela trabalho obsoleto. Até 40 candidatos totais, disponibilidade desconhecida não vira confirmação.
- ApiCacheClient: reconsulta cache após aguardar fila, separa cooldown/orçamento de credenciais próprias e compartilhadas, preserva cache offline; esgotamento local de visitante não aplica cooldown até o dia seguinte à conta. Não compartilha futures canceláveis entre clientes.
- Calendário: janela persistente de 2h para o mesmo conjunto de séries/animes em andamento, 5 min para refresh manual; alterações no conjunto permitem revalidar. Não é garantia de economia em todos os provedores (integrações Steam/PSN continuam individuais; IGDB compartilhada pendente). Teste de quota local adicionado; CI e deploy da versão endurecida pendentes.

## Revisão pré-publicação
- Adaptado compartilhamento de PNG (obra, coleção, perfil, retrospectiva, conquista) com XFile.fromData na web e arquivo temporário no Android. Capa de coleção importada via bytes. Testes reais de download/compartilhamento ainda pendentes.
- Release passa a gerar build web e unificar artefato Pages com version.json e perfil/index.html. Variáveis de ativação do catálogo e OAuth web permanecem false por padrão até validação. Se build web falhar, publicação Pages não ocorre; asset version.json da release continua sendo fallback do APK.
- Manifesto com ícones maskable, instruções de instalação nos Ajustes e README. Smoke test Chromium no CI verifica abertura do banco, primeira renderização e recarga em 360/1024/1440 px; não substitui testes CRUD, responsividade visual, Safari, offline e sessão.
- Bloqueios para fechamento: CI verde (inclusive builds e smoke), credenciais e OAuth web, ativação segura do catálogo e IGDB, ocultação de obras em Descobrir, Web Push e offline, validação de paridade/importação e persistência. PR de fallback do portal só após publicação. Não declarar pronto antes da validação.

### Prioridade das APIs pessoais e ativação
- Cache fresco primeiro; chave própria em novas chamadas; fallback para o catálogo Miau apenas quando o orçamento local positivo se esgota, existe cooldown de quota ou provedor informa 429/erro semântico de limite. Não usar fallback para chave inválida, pesquisa vazia ou erro comum. Limite local zero mantém modo cache-only. Fallback não transmite a chave pessoal, usa cota compartilhada independente e não é recursivo. Testes adicionados.
- Welcome e Ajustes explicam benefício de chaves próprias sem exigir configuração. Release APK e web usam MIAU_SHARED_CATALOG_ENABLED=true por padrão, podendo desativar via variável do repositório. Builds de teste continuam independentes.
- Proprietária informa secrets e ativação cadastrados. Edge function miau-catalog v8 publicada com limites reforçados e verify_jwt=false exclusivamente nesta função pública de metadados; bearer presente é verificado por Auth, GET administrativo exige service role, visitantes dependem de MIAU_CATALOG_ENABLED e MIAU_CATALOG_GUEST_ENABLED. Não alterar outras funções. Teste HTTP externo bloqueado por DNS no ambiente do agente; credenciais e respostas reais ainda não confirmadas. IGDB compartilhada segue pendente.

### IGDB compartilhada (16/12/2026)
- Integração de estimativas: busca estruturada por título e tempos por ID, sem aceitar APICalypse arbitrário. Cliente mantém prioridade das credenciais pessoais, fallback em 429/cooldown e cache local de estimativas; sem credenciais usa catálogo compartilhado quando ativo. Não compartilha horas jogadas nem credenciais do usuário.
- Servidor: 600 chamadas/dia, 12/min e 2/s, visitantes até 10% da cota; tokens Twitch reutilizados em tabela separada com RLS e acesso service_role, renovação limitada globalmente. Cache de metadados 24h. Migration aplicada e permissões verificadas (anon/authenticated sem leitura/escrita); Edge Function v9 publicada. Secrets informados pela proprietária, mas consulta real à Twitch/IGDB ainda não validada; CI pendente. IGDB não admite chamadas diretas do browser (CORS): fluxo com credenciais pessoais na web ainda precisa de solução segura/validação, sem enviar secrets ao proxy compartilhado. Uso não comercial sujeito aos termos IGDB/Twitch.

### Descobrir — cards estilo comfortable grid
- Pôster 2:3, título sobre degradê e sem nota, plataforma ou ícone de adicionar no card. Desktop e categoria individual em grade; visão Todos no celular conserva seções horizontais com aproximadamente três pôsteres visíveis. Detalhes mantêm avaliações e status.
- Em detalhes de obra ainda não salva e sem status selecionado, botão + acima do coração retorna a obra como planejada pelo fluxo existente de persistência; não exige Salvar novamente. Obras existentes não são alteradas pelo atalho. Testes adicionados, validação visual e CI pendentes.

### Conta Miau Web — revisão de sessão e retorno OAuth
- Renovação do token serializada por runtime (catálogo, perfil e backup); clientes concorrentes releem a sessão antes de renovar. Teste com seis clientes e reabertura acrescentado. Não garante coordenação entre abas/processos distintos.
- Link de perfil sem login direciona à aba Perfil na web; ao concluir login, retoma destino pendente. Métodos browser History/Location com receiver explícito, código de retorno retirado da URL e meta referrer no-referrer.
- Portal Miau Conta #8 e #9 constam mesclados. Não foi registrado novo cliente no Supabase: conector não oferece gestão OAuth. Registrar cliente público separado, PKCE, callback HTTPS exato https://claralimasilva.github.io/Miauboxd/ (se mantiver essa origem), sem secret de cliente no frontend. Variáveis do portal MIAU_MIAUBOXD_WEB_CLIENT_ID e MIAU_PORTAL_MIAUBOXD_WEB_ENABLED; GitHub Actions MIAU_OAUTH_WEB_CLIENT_ID e MIAU_OAUTH_WEB_ENABLED. Ativar só após revisar confiança de TODOS os sites da mesma origem github.io (paths não isolam storage) ou configurar domínio exclusivo no GitHub Pages, ajustar allowlist/callback e validar. Login de teste, reload, recuperação, backup e logout em navegador/Safari ainda pendentes; nenhum secret alterado nesta etapa.

### Ativação OAuth Web — conferência administrativa
- Consulta somente leitura à lista de clientes OAuth ativos confirmou apenas Miauboxd Android e Miau Remédios; nenhum cliente web. Variáveis MIAU_MIAUBOXD_WEB_CLIENT_ID e MIAU_PORTAL_MIAUBOXD_WEB_ENABLED não constam no portal Vercel. Nenhum secret lido nem alterado.
- Criar em Authentication → OAuth Apps: Miauboxd Web, tipo Public, redirect HTTPS exato (origem Pages atual após revisão de confiança, ou domínio exclusivo), authorization_code e refresh_token, token endpoint authentication none. Não inserir diretamente em tabelas internas de Auth. Guardar somente client ID público.
- Preflight da release rejeita ID ausente/inválido e IDs Android conhecidos quando OAuth web ativo. Depois de registrar cliente, configurar as variáveis correspondentes, revisar isolamento de origem, publicar e validar login/reload/logout. Não habilitar flags antes dessa etapa.

### Cliente OAuth Web registrado
- Confirmado via consulta somente leitura ao Supabase: Miauboxd Web, ID `9ba73ad7-6021-4119-a689-2ab14e2b6b27`, Public, callback `https://claralimasilva.github.io/Miauboxd/`, authorization_code + refresh_token, token_endpoint_auth_method none. Cliente Android não alterado.
- Client ID público configurado como padrão no aplicativo e na release. Vercel miau-conta: variáveis production MIAU_MIAUBOXD_WEB_CLIENT_ID e MIAU_PORTAL_MIAUBOXD_WEB_ENABLED criadas, flag false. Nenhum segredo necessário. Não houve redeploy do portal. Ativação continua condicionada à revisão da origem Pages compartilhada, publicação e teste real.

### Web Push — etapa de inscrição
- Service worker próprio para receber notificações e abrir apenas URLs da raiz do app; bridge browser via JS interop e stubs nativos. Não cacheia credenciais, APIs ou dados da conta. Configuração de instalação iOS permanece necessária (iOS/iPadOS 16.4+, tela inicial, consentimento por gesto).
- Ajustes → Widgets e notificações → Notificações Web: inscrição explícita por dispositivo com Conta Miau, desinscrição e remoção no logout. SQL versionado com RLS por proprietário. Flags MIAU_WEB_PUSH_ENABLED (false por padrão) e MIAU_WEB_PUSH_PUBLIC_KEY. Nenhuma chave privada no frontend.
- Pendente: validação e aplicação da migration, geração/provisionamento seguro de VAPID, emissor autenticado com allowlist de hosts push e proteção SSRF, fila/limites/dedup, limpeza de endpoints expirados, agendamento de lembretes e episódios e eventos sociais, testes reais Safari/Chromium. Ainda não há entrega de notificações em produção. Worker será integrado ao cache offline na etapa correspondente; verificar conflito com workers Flutter legados.

### Web Push — fila e emissor
- Migrations de inscrições e fila aplicadas em miau-apps (RLS; inscrições somente do proprietário, fila e RPC de claim/finish exclusivamente service_role). Endpoint único por app; cancelamento da inscrição remove os jobs correspondentes. Fila com chave única por dispositivo/evento, claim atômico e lease, até três tentativas; recuperação após falha pode repetir envio, tag de notificação ajuda a substituir duplicatas. Expiração e TTL limitados.
- Emissor miau-web-push preparado, web-push 3.6.7 fixado, allowlist de hosts, HTTPS sem redirects, no máximo 10 jobs por execução e 2 envios simultâneos. Apaga endpoints expirados 404/410, mensagens genéricas sem dados privados. Validação CI acrescentada. Ainda não publicado/ativado; provisionamento VAPID, produtor de eventos, cron seguro, limpeza da fila e teste real são próximos passos. Sem disparos externos nesta etapa.

### Web Push — eventos e provisionamento
- Migration de eventos aplicada: substituição atômica de agenda por dispositivo, chaves SHA-256, até 100 eventos/tipo, janela de 30 dias, chamadas autenticadas e limitadas. Rotina Flutter envia lembretes de 14 dias calculados no horário local e episódios conhecidos de até 30 dias; ao ativar, salvar obra ou atualizar calendário. Sem novas consultas de catálogo. Requer reabrir o app para renovar agendas futuras e manter lançamentos atualizados. Sincronização entre aparelhos ainda depende da atualização de cada dispositivo. Social coleta novos follows/solicitações recentes (15 min), respeita notify_social e bloqueios; aceite posterior não coberto ainda. Envio genérico abre app, não obra específica.
- Geração local segura: node scripts/setup-web-push.mjs mailto:EMAIL_DE_CONTATO cria .miau-web-push.env com permissão 0600, não sobrescreve e exibe somente chave pública. Arquivo ignorado pelo Git. No computador, executar supabase secrets set --project-ref gpdlrimrskohvgcanuod --env-file .miau-web-push.env; cadastrar apenas chave pública em GitHub Actions vars. Não copiar chave privada para GitHub, Vercel ou chat.
- Para agendar: guardar token de dispatch (não service_role) em Vault com nome miauboxd_push_dispatch_token, agendar pg_cron/pg_net para chamar POST /functions/v1/miau-web-push com bearer específico; manter desativado até validar funções/CI/segurança de origem. Não criado cron ou ativação. Emissor e função de agendamento ainda não implantados. Corrigidos avisos Flutter dos widgets novos. Testes reais pendentes.

### Web Push deployment, maintenance and offline PWA
- Published Edge Functions miau-web-push and miau-web-push-schedule, version 1 ACTIVE, own authentication; no secret set and no external delivery tested. Cron miauboxd-web-push every five minutes created inactive, reads dedicated token from Vault without exposing it. Daily miauboxd-maintenance active, expires catalog cache and quota records and old push jobs. Migration applied and cron state checked.
- VAPID setup still requires operator: run scripts/setup-web-push.mjs locally after merge or on branch, upload .miau-web-push.env via Supabase CLI or Edge Function Secrets; store the same dispatch token in Vault as miauboxd_push_dispatch_token. Do not disclose private key/token in chat. Set only public key as GitHub Actions variable. Enable MIAU_WEB_PUSH_ENABLED in Supabase and GitHub only after auth/origin review and validation, then activate cron. Public ID for OAuth is configured; both OAuth flags remain disabled. Vercel portal flag needs activation and redeploy after review; GitHub flag MIAU_OAUTH_WEB_ENABLED needs true. No need to register another OAuth client.
- Offline: build-generated public static shell manifest and versioned caches; same-origin exact allowlist only, no private API or callback URLs cached. Single service worker for offline and push, no Flutter legacy worker registration. Old worker remains until open tabs close; update notice, Chromium offline reload test. First download requires online; browser storage eviction can remove offline data; integrations and server operations require connection. Safari and full CRUD offline still pending.
- Web IGDB uses shared catalog (personal credentials Android only due to CORS); HTTP Retry-After date handling conditional web/native. Tests added for schedules. No claim of passing Flutter CI or actual delivery. Remaining: check all CI, review same-origin trust across GitHub Pages projects (or custom domain), VAPID/secrets, browser auth/backup, real API calls, push iOS/desktop, multi-tab storage and offline CRUD. Social acceptance notifications and specific push work links still not implemented.

### VAPID provisionado pelo operador
- Operador informou que cadastrou as cinco variáveis no Supabase. Chave pública validada como ponto P-256 não comprimido de 65 bytes e cadastrada como padrão público da release; variável GitHub opcional permite rotação. Não foi possível conferir os secrets remotos nem correspondência com a chave privada. Flags continuam desativadas. Falta copiar o mesmo token de dispatch para o Vault `miauboxd_push_dispatch_token` (sem divulgá-lo), validar configuração e liberar cron após testes.

### Fechamento técnico e condições de publicação
- VAPID: operador cadastrou e corrigiu secrets; readiness autenticado anterior retornou HTTP 200, ready=true, publicKeyMatches=true, enabled=false. Token do Vault validado sem divulgação. Não é necessário gerar novas chaves.
- Migrations de notificações canônicas e destinos aplicadas. Coleta usa avisos sociais oficiais, inclusive aceite, e cancela avisos lidos/bloqueados/inativos. Funções miau-web-push v11 e miau-web-push-schedule v9 publicadas; destinos relativos são restritos a identificadores públicos, com título genérico, sem credenciais ou avaliações. Notificações sem identificação pública abrem a raiz. Entrega real ainda não testada.
- Verificações do commit anterior: 364 de 365 testes Flutter passaram, análise/SQL/Deno passaram; o teste de inclusão rápida travou por aguardar animações de painéis assíncronos. Corrigido teste para verificar a interação após animação da rota e inicializar armazenamento de teste. Nova validação necessária; não declarar sucesso antes do resultado.
- Segurança: GitHub Pages em claralimasilva.github.io compartilha origem entre caminhos de todos os projetos. Conector não permite comprovar todas as páginas publicadas e scripts da origem. Por isso, release inicial mantém conta/backup/credenciais pessoais e push desativados, inclusive login tradicional; biblioteca local e catálogo compartilhado funcionam independentemente. Android preservado. MIAU_OAUTH_WEB_ENABLED só deve ser true após decisão explícita sobre confiança de toda a origem ou implantação em domínio exclusivo com callbacks/CORS/links ajustados. MIAU_WEB_PUSH_ENABLED exige essa liberação e chave pública válida. Não ativar cron enquanto secret de habilitação false. Portal Vercel também requer flag e redeploy após decisão. Validação real Safari/Chromium, sincronização, limites de integração e offline permanece requisito de lançamento completo. PR não mesclado.

### Mudança para origem exclusiva na Vercel (decisão da proprietária)
- Projeto miauboxd criado na equipe miau-apps (Hobby), domínio verificado https://miauboxd.vercel.app/. Build Flutter 3.50.3 via scripts/build-vercel-web.sh, saída build/web; prévias sem autenticação/push, produção exige flags e origem exata. APK, release, checksum e version.json permanecem no GitHub; Pages conserva perfil e redirecionamento sem encaminhar tokens OAuth.
- Supabase miau-catalog v17, miau-web-push v12 e miau-web-push-schedule v10 publicados com a nova origem. Portal Conta Miau PR #10 atualiza callback e fallback dos links. Antes de habilitar login, substituir redirect URI do cliente público existente 9ba73ad7-6021-4119-a689-2ab14e2b6b27 por https://miauboxd.vercel.app/ no painel OAuth Apps. Não criar outro cliente, nem alterar Android. VAPID e token existentes continuam válidos; inscrições push e dados locais do navegador não migram automaticamente entre origens.
- Verificar preview/CI, mesclar portal e app após validação, publicar produção, habilitar flags de OAuth no app e portal e redeploy, testar autenticação e backup; então habilitar push no frontend e Supabase e ativar cron. Sem exposição de segredos. Nenhum merge efetuado pelo agente.
