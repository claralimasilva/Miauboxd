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
- [ ] Definir origem HTTPS do web app (preferência: Vercel, sem alterar portal de autenticação); preservar release Android e version.json.
- [ ] CI: formatação, análise, testes Dart, build web, build Android, smoke tests de navegador; validar instalação e persistência em iPhone/Safari e desktop.
- [ ] README, link web, instruções iOS/Android, matriz de funcionalidades e changelog.
- [ ] Finalizar só após merge do Batch 53 e verificações; registrar limitações reais de plataforma, sem declarar paridade não testada.

Status: planejamento. Nenhuma alteração funcional nesta etapa.
