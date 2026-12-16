# Batch 51 — Miauboxd Social

PR #104 / issue #101. Não mesclar até completar as etapas e verificar CI.

## Progresso
- [x] Integrar a main após o Batch 50.
- [x] Preparar SQL inicial de identidade social isolada, adesão por criação explícita e perfil privado.
- [x] Cliente vinculado à Conta Miau, validação de campos, criação/edição/exclusão explícitas e testes unitários.
- [x] Tela de perfil online separada do perfil local em Ajustes.
- [ ] 51.1 — avatar, busca segura, compartilhamento de identificador, demais tabelas, migração e CI.
- [ ] 51.2 — seguir/deixar de seguir, solicitações, privacidade granular e bloqueios.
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
- [ ] Acrescentar ao perfil seções independentes Avaliações e Comentários/Resenhas, com filtros por tipo de obra, ordenação por data, paginação e identificação de obra/temporada/episódio. Reutilizar rating, review, subRatings, subReviews e subEmotions existentes; estrelas amarelas e meia estrela, sem alterar as avaliações locais.
- [ ] Ao tocar em uma obra de outra pessoa, reutilizar a tela e o carregamento de detalhes do Descobrir (capa, sinopse, metadados, disponibilidade, elenco e temporadas/episódios conforme a fonte e o tipo). Não duplicar a lógica dos catálogos; prever fallback para obras manuais ou indisponíveis.
- [ ] Acrescentar seção identificada com o dono do perfil: status, favorito, progresso, nota geral, resenha, notas e comentários por episódio e emoções dos gatinhos quando autorizados. Distinguir avaliações pessoais de comentários de terceiros em atividades sociais. Não revelar informações ocultadas nem contagens de conteúdo privado.
- [ ] Exibir detalhes do catálogo independentemente das avaliações sociais autorizadas; botão para adicionar à biblioteca própria ou abrir a instância local correspondente, sem copiar automaticamente status, histórico, notas, resenhas ou progresso alheios. Preservar identidades e plataformas distintas.
- [ ] Aplicar antisspoiler a textos, notas de episódios, imagens e emoções que revelem conteúdo não assistido; permitir revelar explicitamente apenas conteúdo autorizado. Respeitar RLS, bloqueios, permissões granulares, obras ocultas e revogação, inclusive em navegação direta e cache. Reconciliar edição/exclusão das avaliações e comentários compartilhados.
- [ ] Testar obras de todos os tipos, metadados ausentes, notas fracionárias, avaliações sem texto, episódios sem nota, comentários ocultos, spoilers, bloqueios e inclusão na própria biblioteca sem alterar dados de terceiros.

## Etapa 51.1 — contrato inicial
O SQL revisável está em `supabase/sql/batch_51_01_social_profiles.sql`.
Não foi aplicado à produção; a CLI Supabase não está disponível neste ambiente.
Gerar a migração versionada com a CLI em ambiente de desenvolvimento antes de aplicar.
A tabela não contém e-mail, backup, biblioteca, token ou dados dos outros apps.
A linha só existe por adesão explícita e pertence ao ID da Conta Miau.
A exclusão da linha não altera SQLite ou backups; a exclusão do usuário em auth.users
remove a linha via FK. Username ASCII minúsculo único, 3–24 caracteres.
Nesta fase ninguém pode consultar outros perfis nem tornar o perfil público.
Não liberar diretório/busca, avatar remoto ou compartilhamento até definir bloqueio
e visibilidade e testar as políticas de acesso. Não há upload retroativo.

Verificação em banco de teste: com dois usuários reais de teste e anon, conferir
criação, username duplicado, leitura/edição/exclusão do próprio perfil, leitura
vazia da outra conta, rejeição de inserção com user_id ou is_private explícitos,
rejeição de alterações nesses campos e negação de acesso anon.
Rollback pré-lançamento: remover apenas a tabela social (perda dos perfis sociais;
não executar após adesão real sem procedimento de exportação/consentimento).

O version.json não deve ser editado manualmente: release.yml o gera a partir do
APK assinado e publica como asset e GitHub Pages.
