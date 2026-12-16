# Batch 52.2 — Segurança e configuração do Google

## Inventário de produção (somente leitura)
- 17 tabelas em public, todas com RLS habilitada. Backup compartilhado usa user_id e app_id; políticas existentes verificam proprietário, não client_id.
- Credenciais Miauboxd e tabelas sociais têm RLS, mas ainda não restringem clientes OAuth.
- Storage contém políticas do Gymiau. Existem RPCs públicas do Gymiau e Miauboxd que chamam funções privadas SECURITY DEFINER; RLS sozinha não é suficiente.
- Edge Functions: delete-miau-account, gymiau-media-maintenance e miau-treino-web-push. Precisam de revisão própria.
- Não foi identificado hook de pre-request configurado no papel authenticator durante a auditoria.
- Não foram lidos dados de usuários, senhas ou tokens.

## Baseline proposto
oauth-deny-baseline.sql é um candidato para ambiente de teste, não migração automática. Acrescenta políticas restritivas sem substituir as originais e bloqueia clientes OAuth no PostgREST até o piloto estar configurado. Sessões tradicionais, inclusive login social direto do Supabase sem client_id, devem continuar operando. Não confundir o client_id do OAuth Server com o ID de cliente do Google.

## Matriz para liberar o piloto
- Cliente OAuth registrado do Miauboxd: somente app_id = miauboxd no backup compartilhado, credenciais próprias, tabelas sociais e RPCs explicitamente permitidas.
- Outros clientes, mesmo do mesmo usuário: nenhum acesso aos recursos do Miauboxd.
- Cliente desconhecido: negar por padrão.
- Sessão tradicional: preservar políticas atuais.
- Exclusão da Conta Miau: exigir reautenticação apropriada e revisão separada da função.
- IDs exatos vêm do painel OAuth Apps; não usar nome de cliente nem metadados editáveis como autorização.
- Validar chamadas diretas a RPC, funções privadas, Realtime, Storage e Edge Functions. Não liberar token OAuth em produção antes desses testes.
- Em staging: testar SELECT/INSERT/UPDATE/DELETE com usuários distintos e clientes distintos, inclusive tentativa de trocar app_id ou user_id, acesso a credenciais e chamadas de funções que usam privilégios elevados. Testar regressão de login, backup, sincronização e logout de todos os apps. Verificar falha fechada em novas tabelas e rotas.

## Configuração Google (ação da proprietária)
1. Abrir https://console.cloud.google.com/auth/overview e selecionar/criar projeto Conta Miau.
2. Configurar marca, e-mail de suporte, público Externo e usuários de teste durante desenvolvimento.
3. Em Clientes, criar ID OAuth do tipo Aplicativo da Web.
4. URI de redirecionamento autorizada: https://gpdlrimrskohvgcanuod.supabase.co/auth/v1/callback
5. No projeto miau-apps: https://supabase.com/dashboard/project/gpdlrimrskohvgcanuod/auth/providers — Google: inserir ID e segredo diretamente no painel. Não enviar o segredo em chat, issue ou GitHub.
6. Manter confirmação por e-mail e URLs atuais. Antes de ativar o portal, definir origem HTTPS exclusiva, adicionar URL exata de retorno e revisar política de privacidade.
7. Manter OAuth Server desativado até a revisão e testes de segurança. Cadastro de clientes públicos sem segredo e com PKCE vem depois.

A configuração de Google não exige habilitar o OAuth Server. A etapa de login central continuará em separado. O conector atual não oferece alteração da configuração hospedada dos provedores OAuth.

Referências: https://supabase.com/docs/guides/auth/social-login/auth-google ; https://supabase.com/docs/guides/auth/oauth-server/token-security
