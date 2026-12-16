## Cliente OAuth (etapa 52.4 inicial)

`MiauOAuthClient` implementa autorização PKCE S256, state aleatório, tentativa em memória de uso único, prazo de dez minutos, callback exato, troca de código por tokens, validação da identidade no UserInfo por HTTPS e renovação pelo endpoint OAuth. Usa scope email, sem exigir ID token ou alterar chaves de assinatura.

Não está conectado à UI nem ao armazenamento de sessão existente. Antes de ativar, registrar cliente público do Miauboxd, definir URL HTTPS verificada por Android App Links e retorno web, persistir transação pendente em armazenamento apropriado com expiração e prevenção de replay, revisar refresh e logout da MiauCloud e validar RLS/RPC/Edge Functions com o client_id registrado. Não confundir client ID Google e client ID OAuth Server. Não solicitar client secret para aplicativo público. Não usar callback compartilhado que possa capturar códigos de outros apps.

Google habilitado segundo confirmação da proprietária; teste real de login ainda pendente. Não ativar OAuth Server em produção. Testes de transporte adicionados; validar CI antes do merge.
