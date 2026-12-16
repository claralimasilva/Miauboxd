# Batch 51 — Miauboxd Social

PR #104 / issue #101. Não mesclar até completar as etapas e verificar CI.

## Progresso
- [x] Integrar a main após o Batch 50.
- [x] Preparar SQL inicial de identidade social isolada, adesão por criação explícita e perfil privado.
- [x] Cliente vinculado à Conta Miau, validação de campos, criação/edição/exclusão explícitas e testes unitários.
- [x] Tela de perfil online separada do perfil local em Ajustes.
- [x] Avatar local, busca exata por username e compartilhamento de identificador.
- [x] 51.1 — tabelas de perfil/identidade, migração aplicada e permissões conferidas. Validação Flutter final pendente.
- [x] 51.2 — seguir/deixar de seguir, solicitações, privacidade granular, obras ocultas e bloqueios; testes SQL aprovados. Validação Flutter final pendente.
- [ ] 51.3 — Amigos, feed, biblioteca autorizada, fila offline e antisspoiler.
- [ ] 51.4 — curtidas, comentários, denúncias e notificações.
- [ ] 51.5 — políticas, testes de isolamento, quotas, desempenho, CI e Android.
- [ ] Documentar migrações restantes, rollback e exclusão.

### Biblioteca no perfil de cada pessoa (51.3)
- [ ] Organizar primeiro por status: Assistindo/Jogando (active), Quero assistir/jogar (planned), Concluído/Zerado (completed), Pausado (paused), Abandonado (dropped) e Favoritos (independente do status).
- [ ] Ao tocar em qualquer entrada, abrir subdivisões Séries, Filmes, Animes e Jogos; reutilizar tipos e status de MediaEntry. Favoritos usa a flag favorite sem remover a obra do status original; favoritos de episódios permanecem separados.
- [ ] Capas, títulos e contadores de obras autorizadas por status e tipo; paginação, estados vazios e atualização após alteração de status, favorito, exclusão ou revogação de acesso. Preservar instâncias por plataforma.
- [ ] Adesão explícita ao compartilhamento da biblioteca existente, sem publicação retroativa automática de atividades. Respeitar visibilidade, seguidores aprovados, bloqueios, obras ocultadas e permissões de progresso/avaliações no servidor; não vazar contadores ou favoritos ocultos.
- [ ] Testar cinco status × quatro tipos, favoritos em qualquer status, mudanças de status/favorito, obras ocultas, perfil privado, bloqueio e navegação.

### Avaliações, comentários e detalhes das obras no perfil (51.3–51.4)
- [ ] Manter no perfil a biblioteca por status e Favoritos, sem abas independentes de Avaliações ou Comentários/Resenhas. Notas, comentários e resenhas pertencem à obra ou ao episódio e aparecem na página de detalhes correspondente, identificados pelo autor. Reutilizar rating, review, subRatings, subReviews e subEmotions existentes, sem alterar avaliações locais.
- [ ] Exibir nos detalhes da obra a média das avaliações da comunidade Miauboxd (escala de 0 a 5), separada de IMDb/TMDB/Metacritic e da nota pessoal, com quantidade de avaliadores e estado "Ainda sem avaliações" quando não houver notas. Para episódios, calcular a média separadamente por episódio. Usar identidade canônica de catálogo e tipo, sem misturar obras ou episódios distintos; cada conta contribui com no máximo uma nota por obra/episódio, mesmo com instâncias locais duplicadas por plataforma. Excluir ausências de nota, não tratá-las como zero; preservar meias estrelas e calcular média sem arredondamento prematuro.
- [ ] Abaixo do nome/avatar de cada autor na seção social da obra ou episódio, mostrar suas estrelas e comentário/resenha, se houver. Quando não houver nota compartilhada, mostrar "Não avaliou" apenas se for possível distinguir ausência de nota de uma nota privada; caso contrário, não revelar o estado privado. Permitir nota sem comentário e comentário sem nota. Identificar em destaque o dono do perfil de origem, quando aplicável.
- [ ] Calcular médias e contagens no servidor apenas a partir de avaliações que o visitante está autorizado a consultar, sem vazar notas privadas, obras ocultas ou usuários bloqueados; aplicar consentimento e antisspoiler nos episódios. Atualizar agregados após edição, remoção, revogação e exclusão de conta. Testar média com notas fracionárias, ausência de avaliações, duplicação por plataforma, isolamento por episódio e privacidade.
- [ ] Ao tocar em uma obra de outra pessoa, reutilizar a tela e o carregamento de detalhes do Descobrir (capa, sinopse, metadados, disponibilidade, elenco e temporadas/episódios conforme a fonte e o tipo). Não duplicar a lógica dos catálogos; prever fallback para obras manuais ou indisponíveis.
- [ ] Na página de detalhes da obra aberta pelo perfil de outra pessoa, mostrar a avaliação, resenha/comentário da obra e status, favorito e progresso autorizados do dono do perfil, com nome/avatar do autor. Ao abrir um episódio, mostrar a nota, comentário e emoção do autor referentes àquele episódio, sem misturá-los com os de outros episódios. Distinguir resenhas da obra de comentários de terceiros em atividades sociais; não revelar conteúdo ou contagens privadas.
- [ ] Exibir detalhes do catálogo independentemente das avaliações sociais autorizadas; botão para adicionar à biblioteca própria ou abrir a instância local correspondente, sem copiar automaticamente status, histórico, notas, resenhas ou progresso alheios. Preservar identidades e plataformas distintas.
- [ ] Aplicar antisspoiler a textos, notas de episódios, imagens e emoções que revelem conteúdo não assistido; permitir revelar explicitamente apenas conteúdo autorizado. Respeitar RLS, bloqueios, permissões granulares, obras ocultas e revogação, inclusive em navegação direta e cache. Reconciliar edição/exclusão das avaliações e comentários compartilhados.
- [ ] Testar obras de todos os tipos, metadados ausentes, notas fracionárias, avaliações sem texto, episódios sem nota, comentários ocultos, spoilers, bloqueios e inclusão na própria biblioteca sem alterar dados de terceiros.

## Etapa 51.1 — contrato inicial
O SQL revisável está em `supabase/sql/batch_51_01_social_profiles.sql`.
Aplicado ao projeto miau-apps por migração registrada `miauboxd_batch_51_profiles_relationships_privacy`, junto com o SQL 51.2, após aprovação do CI SQL. Não reaplicar os scripts diretamente ao ambiente de produção.
A tabela não contém e-mail, backup, biblioteca, token ou dados dos outros apps.
A linha só existe por adesão explícita e pertence ao ID da Conta Miau.
A exclusão da linha não altera SQLite ou backups; a exclusão do usuário em auth.users
remove a linha via FK. Username ASCII minúsculo único, 3–24 caracteres.
O contrato inicial foi estendido pela etapa 51.2 com descoberta opcional, relações e bloqueios. Não há upload retroativo nem publicação de biblioteca nesta etapa.

Verificação em banco de teste: com dois usuários reais de teste e anon, conferir
criação, username duplicado, leitura/edição/exclusão do próprio perfil, leitura
vazia da outra conta, rejeição de inserção com user_id ou is_private explícitos,
rejeição de alterações nesses campos e negação de acesso anon.
Rollback pré-lançamento: remover apenas a tabela social (perda dos perfis sociais;
não executar após adesão real sem procedimento de exportação/consentimento).

O version.json não deve ser editado manualmente: release.yml o gera a partir do
APK assinado e publica como asset e GitHub Pages.

## Etapa 51.2 — relações compactas e privacidade
- [x] SQL de seguidores/solicitações e bloqueios, índices direcionais e RLS.
- [x] Avatar como smallint (0–5), descoberta e compartilhamento opt-in, flags booleanas.
- [x] Teste SQL em PostgreSQL descartável por GitHub Actions, sem credenciais Supabase.
- [x] Cliente e interface de busca, seguindo/seguidores, solicitações, bloqueios, perfil público/privado e descoberta.
- [x] Permissões granulares, exclusões de obras e testes SQL de acesso; falta validar CI Flutter do HEAD final.
- [x] Migração isolada aplicada ao Supabase e verificação do esquema, RLS e grants; validação REST em dois clientes e Android ainda pendente.

Perfis privados só exibem o cabeçalho para outras contas se a pessoa ativar descoberta ou tiver relação de seguimento (inclusive solicitação pendente). A biografia faz parte do cabeçalho. Bloqueio remove relações nos dois sentidos; desbloquear não restaura seguidores. Acesso à biblioteca, progresso, avaliações e atividades permanece negado até as políticas específicas da etapa 51.3. O helper de bloqueio é restrito a schema não exposto e só verifica pares que incluam auth.uid().

### Economia de armazenamento
Não criar buckets de imagens: avatares são presets do APK, guardando só um smallint. Biblioteca social será projeção mínima com IDs canônicos e campos necessários; capas/sinopses vêm dos catálogos. Guardar notas em unidades de meia estrela (smallint 1–10, null sem nota), favoritos booleanos, uma nota por conta/obra/episódio, comentários limitados, páginas de 20 registros. Sem Realtime obrigatório, sem cópias de backups ou médias persistidas. Índices adicionais só com justificativa de consulta e medição. Definir limites de feed e notificações com retenção antes de ativar; não apagar conteúdo permanente por política de retenção de feed. Medir tamanho real e tráfego após testes de carga.

## Navegação do perfil (solicitação da mantenedora)
- [x] Engrenagem junto à busca no cabeçalho; Ajustes abre painel independente, preservando expansão, rolagem, tema e aba atual.
- [x] Perfil substitui Ajustes na quinta posição da navegação; mantém cinco abas e deslize lateral.
- [x] Componente comum de cabeçalho e agrupamento da biblioteca por status/tipo/favoritos; prévia local acessível sem login, edição online separada e cartão PNG preservado.
- [x] Abrir cabeçalho de outros perfis pelas relações sociais, consultando o servidor com a conta esperada.
- [ ] Carregar biblioteca autorizada do visitante e prévia fiel das permissões (51.3). A versão atual é explicitamente prévia local, não afirmar que dados já foram publicados. Capas, contadores sociais e detalhes de obras alheias ainda pendentes.
- [ ] Validar testes de navegação e CI.

## Cartão de estatísticas — redesign aprovado
- [x] Cartão dinâmico quadrado/Stories com laço vetorial, bordas arredondadas, patinhas, corações, brilho, seis indicadores com ícones e rodapé decorativo. Mantém apenas o logo original, sem gatinho adicional acima dele.
- [x] Cores derivadas do ColorScheme atual em qualquer paleta e modo claro/escuro. Renderização local do PNG, sem novo asset de imagem, upload ou consumo Supabase. Controles de privacidade existentes preservados.
- [x] Testes de renderização em múltiplas paletas, ambas as luminosidades e formatos, e verificação de logo único; CI pendente.

## Fechamento 51.1–51.2: preferências e exclusões
- [x] Editor de perfil salva permissões granulares de biblioteca, progresso, notas/comentários e atividades; desativadas por padrão.
- [x] Obras ocultas por chave SHA-256 de instância (tipo + ID local), sem enviar títulos; tabela owner-only e exclusão em cascata.
- [x] Prévia local para visitante autorizado filtra obras ocultas e respeita o compartilhamento da biblioteca. Não é publicação real.
- [x] Helper de autorização no schema privado para as futuras projeções da etapa 51.3: biblioteca como permissão mestra, escopo específico, aprovação de seguidor e bloqueio, exclusões individuais. Não expor como RPC.
- [x] Testes de privacidade SQL aprovados no run 49699845479; testes Dart adicionados, CI Flutter final pendente.
- [x] Migração aplicada e verificada no Supabase real; 4 tabelas vazias, 80 KiB de alocação inicial total, RLS ativo, acesso anon negado, sem alteração nos backups existentes.

### Registro de implantação 51.1–51.2
Migração `miauboxd_batch_51_profiles_relationships_privacy` aplicada ao projeto miau-apps, usando os scripts 51.1 e 51.2 do commit `7734bf7e6b20cb42618f5a008aec01410cffb28d`. CI PostgreSQL 17.12 descartável: run 49699845479 aprovado. Pós-migração: quatro tabelas sociais, 15 políticas RLS, nenhum perfil criado, nenhum acesso anon, falsificação de proprietário negada, helper retorna falso sem usuário autenticado. Advisor de segurança manteve apenas o aviso pré-existente de proteção de senhas vazadas desativada. Não foram alteradas configurações globais de autenticação, dados dos outros aplicativos, nem backups. A camada de biblioteca/atividades/comentários, ocultação de atividades individuais, testes REST de duas contas e validação Android continuam nas etapas 51.3–51.5. Não criar buckets ou branch paga. O rollback futuro deverá preservar dados sociais reais e nunca tocar as tabelas dos demais apps.

## Etapa 51.3 — primeira implementação integrada
- [x] Projeção mínima da biblioteca por conta/instância: hash, tipo/status/favorito, título, identificador de catálogo e plataforma; sem capa, sinopse, progresso, resenha, credenciais ou backup.
- [x] RLS aplica permissões e bloqueios, exclusão ao ocultar, revogação e exclusão em cascata. Contagens autorizadas de seguidores/seguindo e obras agrupadas.
- [x] Perfil visitante, listas paginadas de 20 obras por status/tipo, capas consultadas pelo cache existente, resolução por ID de catálogo sem adivinhação por título, reutilização do fluxo Descobrir para abrir/adicionar sem progresso alheio.
- [x] Feed inicial: uma alteração recente de status por obra, 30 dias de visibilidade, sem cópia de metadados, sem retroatividade na primeira publicação; detalhes ocultos até revelar e reautorizar.
- [x] Sincronização manual ou automática com adesão por dispositivo/conta, digest local, debounce e tentativas com backoff; reconciliação transacional do snapshot local salvo, sem fila duplicada. Limite inicial de 5.000 obras e 1,8 MB por requisição de cliente. Não habilitar em múltiplos dispositivos simultaneamente.
- [ ] Validar Flutter e Android, migração e REST reais. Episódios/progresso granular, fila de eventos individuais (incluindo importações e Desfazer), feed completo, comentários e proteção antisspoiler de episódios nas próximas revisões. Atualização de perfil/atividade após voltar de uma tela e visibilidade real devem ser testadas entre contas. A prévia local não garante que a publicação esteja atualizada.

## 51.3b — progresso, atividades e antisspoiler
- [x] Progresso opcional em tabela separada, apenas dois inteiros por obra episódica, RLS granular; revogação apaga dados e eventos de episódio.
- [x] Feed de episódio recente quando uma obra previamente publicada aumenta em um episódio com registro local ainda válido. Sem publicação retroativa inicial; lote de mais de cinco obras alteradas não gera atividades. Mantém apenas o último evento por obra; sincronizações idênticas não recriam evento removido.
- [x] Minha atividade pode ser removida individualmente, sem apagar a obra. Feed alheio oculta detalhes até revelação e revalidação do evento exato; progresso visível somente quando autorizado.
- [ ] CI, migração e teste real. Coordenação multi-dispositivo e fila de eventos individuais completa ainda pendentes; as alterações intermediárias são coalescidas e não preservam histórico social de cada episódio.

## 51.3c — coordenação entre dispositivos
- [x] Revisão atômica por conta no schema privado, CAS no RPC v3 e revogação dos endpoints de escrita antigos; dispositivo desatualizado não substitui publicação automaticamente. Confirmação explícita para escolher a versão local, sem modificar a biblioteca SQLite.
- [x] Cursor persistente por conta com ID de tentativa e digest; resposta perdida pode ser reconciliada sem duplicar publicação; alterações offline permanecem na biblioteca local e são reenviadas na próxima sincronização autorizada.
- [ ] CI e implantação. Não é merge bidirecional de bibliotecas: conflitos requerem escolha explícita, e feed conserva apenas o evento mais recente por obra. Fila histórica de todos os eventos individuais ainda não implementada.

## 51.3d — última alteração vence (substitui confirmação manual do 51.3c)
- [x] RPC v4 decide automaticamente pela data UTC da alteração local persistida, não pela data de upload. Data futura acima de cinco minutos é rejeitada; empate entre dispositivos conserva a publicação existente. Revisão anterior do mesmo dispositivo permite atualizar projeções de privacidade sem renovar a data.
- [x] Sem confirmação manual de conflito, sem mesclagem de bibliotecas ou alteração da biblioteca local pelo perfil social. Versão antiga é ignorada e sincronização automática continua ativa. Dados anteriores à marcação de data recebem data zero conservadora, não data artificial de instalação.
- [ ] CI/implantação e validação de aparelhos reais. O horário depende do relógio local e o feed continua coalescido por obra.

## 51.3e — prévia publicada e atualização
- [x] Prévia consulta a biblioteca efetivamente publicada, usa as mesmas seções dos visitantes autorizados e respeita a permissão de publicação. Não representa acesso de visitante bloqueado ou não aprovado.
- [x] Ordem/ícones de status iguais à biblioteca local; atualização manual e ao retornar de listas, detalhes, amigos e atividades; atalho de atividades dentro de Amigos.
- [ ] Validar Flutter/Android; CI anterior (a183959) aprovado em Flutter e SQL. Fila histórica de eventos offline continua pendente.

## 51.4 — Curtidas, respostas e menções em comentários (escopo adicional)
- [ ] Curtir/descurtir comentários, resenhas compartilhadas e respostas de outras pessoas, com contagem autorizada e uma curtida por conta/alvo.
- [ ] Responder diretamente a comentários/resenhas de obras, episódios e atividades; exibir autor com avatar e @handle, preencher @handle do destinatário ao tocar em Responder e permitir mencionar outros perfis por @username. Menções devem resolver IDs de perfil autorizados, sem expor e-mails ou usuários bloqueados.
- [ ] Exibir respostas encadeadas de forma compacta (um nível visual, respostas adicionais agrupadas/paginadas), com edição/exclusão de conteúdo próprio, denúncia, antisspoiler, RLS, limites de tamanho/frequência e revogação de acesso em toda a conversa.
- [ ] Notificações opt-in de curtidas, respostas e menções, sem duplicatas, sem notificar a própria ação e sem entregar conteúdo de contas bloqueadas/ocultas. Tocar em @handle abre perfil autorizado; tocar na notificação abre o contexto da obra/episódio/atividade e comentário, se ainda acessível.
- [ ] Armazenar relações compactas por IDs (sem copiar texto, avatar ou handle em cada curtida/notificação), carregar respostas sob demanda e testar remoção do comentário pai, alteração de username, bloqueios, spoilers, concorrência e idempotência.

## 51.4a — avaliações sociais
- [x] Projeção consentida de notas/resenhas de obras e episódios, emoções locais, meia estrela em smallint e ausência de nota null. Identidade por catálogo/tipo/episódio, uma linha por conta; obras manuais sem ID verificado excluídas da média; instâncias com alias canônico comum deduplicadas. Empate de instâncias escolhe o primeiro ID local em ordem estável, sem alterar avaliações locais.
- [x] RPC v5 integra projeção de avaliações à publicação mais recente; RLS e revogação, média calculada sob demanda, sem duplicação de imagens ou médias persistidas.
- [x] Botão sob demanda nos detalhes e episódios, autores @handle/avatar, nota individual com RatingStars (assets/star.png e assets/star_half.png), EmotionCat existente, média separada, comentário e emoção ocultos até revelar; episódios exigem revelação antes de carregar.
- [ ] Validação SQL/Flutter, implantação, identidade entre provedores sem alias comum, origem do perfil em destaque, curtidas/respostas/menções, notificações e denúncias.

## 51.4b — interações em avaliações
- [x] Curtir/descurtir avaliação e resposta, unicidade por conta/alvo, contagens sob RLS, paginação sob demanda de 20 respostas.
- [x] Responder a autor ou participante usando @handle associado ao UUID do perfil (não duplicar username); resposta plana/compacta, edição e remoção próprias, abertura de perfil pelo handle. ID estável durante retry do envio, limite de 1.000 caracteres, 30 respostas/hora e 1.000 respostas por autor.
- [x] Revogação/exclusão da avaliação remove respostas/curtidas associadas, bloqueios e perfil não visível filtram as interações. Testes SQL adicionados.
- [ ] CI e implantação; menções livres no texto, notificações, denúncias e interações nas atividades ainda pendentes. Respostas são online, não têm fila durável offline nesta etapa.

## 51.4c — feed e menções
- [x] Curtidas/respostas em atividades reutilizam diálogo e serviço de interação; UUID da atividade muda quando o evento recente é substituído, excluindo interações antigas em cascata. O feed mantém um evento por obra; não há histórico permanente de comentários do evento substituído.
- [x] Menções livres @handle em resenhas/respostas são destacadas e abrem perfil após consulta exata com RLS; endereços de e-mail não são interpretados como menções. Abertura por handle atual, sem IDs persistidos para menções livres (vínculo histórico e notificações ainda pendentes).
- [ ] CI e implantação, notificações, denúncias e moderação.

## 51.4d — notificações internas
- [x] Central acessível pelo sino do Perfil, indicador de novas notificações, marcar uma/todas como lidas, opt-in por conta (desativado inicialmente), sem push. Solicitações, seguidores, curtidas, respostas e menções geram registros compactos de IDs, sem duplicar texto ou imagens.
- [x] Retenção visível de 30 dias, teto de 200 por destinatário, paginação de 20. RLS, deduplicação, limpeza em revogação e exclusão de alvos, sem alertar o próprio autor. Abrir a conversa requer revelar spoilers e revalidar acesso; solicitações abrem a lista correspondente.
- [ ] CI, implantação e validação real. Menções têm destinatário persistente na notificação, mas o link textual continua resolvendo o handle atual; destaque de resposta específica, contexto completo de obra/episódio e push ficam pendentes. Não há notificação retroativa para usuários que ativarem a opção.

## 51.4e — denúncias, moderação e referências permanentes
- [x] Denúncias de resenhas, atividades e respostas, motivos fixos, uma por conta/alvo, teto de 20/dia e 500 por conta. Só denunciante vê seu registro; moderação exclusivamente pelo operador no SQL Editor (sem senha de administrador no APK). Decisão humana pode ocultar ou arquivar; RLS filtra conteúdo oculto, reações e notificações associadas. Supressão de resenha resiste a ressincronização com mesmo ID canônico.
- [x] Menções em novos textos/editados vinculadas a UUID no servidor (até 10 handles por texto), sem reatribuir ao dono posterior de um handle. Consulta sob RLS; menções antigas sem vínculo não abrem perfil até nova edição/publicação.
- [x] Notificação abre contexto de obra/episódio e carrega/destaca a resposta alvo diretamente, inclusive fora da primeira página.
- [ ] CI final, migração e validação real; sem dashboard administrativo no aplicativo, push ou fila offline de respostas. A moderação opera no SQL Editor; ver docs/social-moderation.md.

## 51.5b — Conta Miau no welcome e autenticação
- [x] Conta Miau opcional na primeira tela de boas-vindas, com biblioteca carregada do SQLite (não lista vazia), login/cadastro real no Supabase; tela de autenticação compartilhada e responsiva, cores do tema e ícone existente, confirmação de senha, mostrar/ocultar, mensagens e recuperação por código.
- [x] Primeiro login cria backup privado apenas se não existir; salva biblioteca, coleções, metas e medalhas. Repetição idempotente, preserva dados locais e remotos distintos, vincula aparelho à primeira conta para evitar envio silencioso a outra. Mesclar dispositivos segue disponível para backups existentes; exclusão de backup não dispara recriação automática. Testes de primeiro backup e conflito adicionados.
- [x] Corrigidos dois lints do Flutter relativos ao import material.dart em social_mention_text.dart e social_report_button.dart.
- [ ] Validar CI e autenticação real. Recuperação por OTP requer template Reset Password no projeto compartilhado com {{ .Token }}; o template não foi alterado pelo MCP. Ver docs/miau-auth-recovery.md. Se já existir backup divergente, a biblioteca local permanece e exige mesclagem explícita.

## 51.5c — descoberta social e visibilidade individual
- [x] Busca por prefixo de @username (mínimo 3 caracteres), resultados paginados e botão Seguir/Solicitar/Seguindo; RLS mantém perfis ocultos e bloqueados fora dos resultados.
- [x] Seção compacta no fim do Descobrir: Buscar pessoas, até três atividades recentes protegidas de spoilers, acesso ao feed completo. Sem polling, sem busca de capas e sem cache em disco. Atualiza ao voltar de Amigos/feed e sob demanda.
- [x] Visibilidade pública por padrão na avaliação de obra e episódio; privado permanece no SQLite/backup pessoal e é omitido da projeção social (nota, texto e emoção). Permissões gerais do perfil prevalecem. A retirada de publicação já enviada depende da próxima sincronização bem-sucedida, automática quando habilitada ou manual. Respostas a threads continuam compartilhadas com os visitantes autorizados, não são mensagens privadas.
- [ ] CI Flutter e validação em duas contas; avaliar busca por nome, retirada imediata de conteúdo privado e controles de visibilidade nos demais caminhos de avaliação.

- [x] Controle de privacidade também no diálogo de avaliação da lista de episódios; prévia social permite revelar individualmente título/status após revalidar acesso. Modelo HTML de recuperação documentado.

## 51.5d — retirada de avaliação e denúncia de perfil
- [x] Busca por nome de exibição e @handle, com limite/paginação e filtros literais. Corrigida corrupção sintática em recuperação e busca, preservando primeiro backup.
- [x] Retirada da avaliação já publicada ao salvar a mudança para privada, quando online, por RPC restrita ao próprio usuário; a data de privacidade impede que snapshots anteriores restaurem a avaliação. Se offline ou a versão for mais antiga, aviso e sincronização posterior necessários. Não altera backups.
- [x] Denúncia de perfil com fila existente; decisão humana restringe perfil/biblioteca social sem apagar conta ou dados locais. Testes SQL de titularidade, duplicação, privacidade e moderação.
- [ ] Validar CI e migração 51.5d; confirmar e-mail configurado pela desenvolvedora em aparelho real. Limpeza automática e benchmarks pendentes.

## 51.5 — Validação real de e-mails SMTP
- [ ] Criar conta de teste com endereço controlado pela desenvolvedora, conferir recebimento e remetente do e-mail de confirmação, abrir link/código e verificar login confirmado.
- [ ] Solicitar recuperação nessa mesma conta, conferir entrega do código e HTML, redefinir senha e confirmar login com a nova senha; verificar que código usado não pode ser reutilizado.
- [ ] Conferir Auth Logs, rejeições SMTP, limites de envio, spam e URL de redirecionamento; registrar evidências sem incluir endereços pessoais, senhas, códigos ou tokens. Não usar contas de usuários reais ou credenciais SMTP em testes/commits.
- [x] Modelo de recuperação configurado pela desenvolvedora. Inspeção preliminar dos logs: nenhum erro textual de e-mail nos registros das últimas 24h consultados; ainda não comprova envio/recebimento dos dois fluxos.

## 51.5e — retenção
- [x] Script de agendamento diário e guia de operação.
- [x] Migração hospedada aplicada e job ativo às 07:15 GMT (04:15 em Fortaleza). Execução manual da rotina retornou zero registros expirados, sem erro.
- [ ] Conferir primeira execução automática no histórico do Cron.

## 51.5f — eficiência da sincronização
- [x] Reutilizar os mesmos bytes UTF-8 para validar o limite de payload e calcular o digest, evitando segunda codificação e alocação temporária. Não alterar formato, revisão nem permissões.
- [x] Revisão inicial de chamadas de rede/cache implementada; medição dedicada dispensada pela mantenedora.

- [x] Feed: uma requisição por página com autor embutido via FKs existentes (antes duas); resenhas: duas requisições (média e página com autor), antes três. RLS continua aplicada às relações; sem cache persistente de dados de terceiros. Testes de contrato HTTP e perfis ausentes adicionados.
- [x] Reutilizar limites temporais durante projeção de histórico e evitar fingerprint duplicado na primeira sincronização.
- [ ] Verificar contrato de embedding no REST hospedado com contas reais. As reduções de chamadas são de projeto; benchmarks dedicados dispensados.

## Decisão de escopo — benchmarks (51.5)
- [x] Benchmarks dedicados de CPU, RAM, FPS e comparação de tempos dispensados pela mantenedora para fechar o Batch 51. Não representam medições executadas. Manter as otimizações já implementadas, diagnósticos existentes, testes automatizados, verificações de segurança, limites de tráfego e validação funcional. Próximo passo: auditoria final de segurança, seguida de validação SMTP/integração e fechamento.

## 51.5g — auditoria final
- [x] RLS e ausência de privilégios anônimos verificados no banco hospedado, inclusive backups existentes; RPCs públicos SECURITY INVOKER, search_path fixo e helpers administrativos não executáveis pelo cliente. Aviso de proteção contra senhas vazadas preexistente permanece; não alterar configuração compartilhada sem avaliação.
- [x] Impedir contorno de moderação pela recriação do perfil: registro mínimo vinculado à Conta Miau, apagado com a conta; perfis moderados excluídos de contadores e impedidos de publicar snapshots. Teste SQL de regressão.
- [x] Bloquear sincronização social de biblioteca local vinculada a outra conta. Sem alteração de backups.
- [ ] CI e migração 51.5g, validação SMTP e REST real.

## 51.5h — validação SMTP
- [x] Consultados logs e contadores agregados de autenticação: últimas 24 horas sem cadastro, confirmação ou recuperação; nenhuma falha textual de e-mail nos registros retornados. Isso não comprova entrega.
- [x] Script interativo `scripts/check_miau_email.py` para teste real com e-mail novo controlado pela mantenedora, sem segredos ou dados pessoais no repositório; testes simulados adicionais de confirmação pendente, limite de envio e código rejeitado.
- [ ] Executar teste real e confirmar recebimento dos dois e-mails, login e código de uso único; depende de caixa de entrada controlada. Não foi criado usuário nem disparado envio nesta etapa.

## 51.5i — fechamento técnico
- [x] Revisão de documentação de funcionalidades, arquitetura e changelog. Mantida a versão automática do workflow de releases; nenhuma versão manual inventada.
- [x] Cenário integrado SQL com três contas: perfil privado, solicitação pendente, aprovação, resenha/atividade, curtida/resposta, notificação, isolamento de terceiro e revogação por bloqueio. Fixture descartável, sem tocar usuários reais.
- [x] Migrações sociais até 51.5g aplicadas; SQL da revisão anterior aprovado. Benchmarks dispensados. E-mail, REST real e Android movidos para `docs/batch-51-post-merge.md` conforme decisão da mantenedora. Nenhuma entrega SMTP foi simulada como real.
- [ ] Aguardar CI final da revisão corrente antes do merge; manter registro de falhas e não desativar testes.

## 51.5j — sair e restaurar a Conta Miau
- [x] Sair em Conta e backup: confirmação, backup remoto validado, conflito impede limpeza, desativa sincronização, limpa biblioteca e preferências pessoais, desconecta e volta ao welcome. Tema e chaves de catálogo permanecem; integrações pessoais de jogos são removidas (não fazem parte do backup).
- [x] Login em aparelho vazio restaura backup existente automaticamente; biblioteca offline não vazia mantém fluxo de mesclagem. Testes de regressão.
- [ ] Flutter e validação em APK, incluindo saída interrompida e widgets.

## 51.5k — backup privado de integrações
- [x] Credenciais permitidas em `LibraryBackup.credentialKeys` sincronizadas separadamente, sem sessão/senha Miau, sem exposição na camada social e sem conteúdo secreto em SharedPreferences. RLS por proprietário, sem acesso anônimo, revisão otimista e exclusão em cascata com backup/conta.
- [x] Login, envio, restauração, mesclagem, backup automático e saída protegida integram a sincronização de credenciais. Conflitos bloqueiam saída; usuário escolhe Enviar/Restaurar. Tokens IGDB de curta duração são regenerados; PSN expirado/revogado pode exigir reconexão. Tema permanece no dispositivo.
- [x] SQL aprovado na revisão 413cdff e migração aplicada no projeto hospedado.
- [ ] CI Flutter final e teste real. Proteção por RLS/TLS e armazenamento seguro local; não é criptografia ponta a ponta. Operadores privilegiados do banco podem acessar os valores armazenados. Não registrar credenciais em logs nem issues.
