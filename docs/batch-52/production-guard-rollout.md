# Proteção OAuth em produção

16/12/2026: migração miau_oauth_pilot_guard_disabled aplicada no projeto miau-apps. Antes da aplicação, o candidato revisado foi executado em transação revertida no esquema real, com 19 políticas e testes de claims fictícios. Após aplicação: 19 políticas restritivas, hook pre_request configurado, cliente Android registrado na lista privada com enabled=false, zero clientes habilitados. Teste SQL pós-aplicação confirmou login direto permitido e OAuth bloqueado. Não houve leitura ou alteração de backups reais.

O servidor OAuth foi habilitado pela proprietária, mas o portal e a flag do APK permanecem desativados. A migração não prova que o gateway HTTP, tokens reais ou todas as funções Edge estão validados. Antes de habilitar o cliente: revisar/implantar os candidatos Edge, validar JWT e consentimento reais, RLS/Storage/RPC, e-mail/Google, App Links e rollback. O registro de clientes não contém segredo.

Para suspender o piloto, manter enabled=false no registro privado e flags do portal/APK desligadas. Não remover políticas existentes. Não executar novamente oauth-pilot-staging.sql na produção.

## Edge Functions — implantação

Em 16/12/2026, delete-miau-account e miau-treino-web-push foram atualizadas para versão 2 no projeto miau-apps. O código publicado foi relido e conferido com os candidatos em docs/batch-52/edge-candidates. A verificação do JWT foi preservada como na versão anterior; a função de push mantém sua validação própria do bearer e o cron separado. Gymiau-media-maintenance não foi modificada. O guard só examina as claims depois de o Auth validar o mesmo token; rejeita client_id presente ou identidade divergente. Exclusão de conta via OAuth exige fluxo futuro de reautenticação seguro; contas tradicionais mantêm o comportamento original.

A chave pública configurada no portal corresponde à chave publishable do projeto. O cliente Android permanece desabilitado no registro privado. Falta teste real dos endpoints com sessão tradicional e OAuth, validação do SDK empacotado e do digest, teste integrado de autenticação, e sincronização das proteções com os repositórios de origem das Edge Functions para evitar regressão em futuros deploys. Não foram executadas exclusões, envios de push ou logins reais nesta etapa.

## Welcome

O welcome e Ajustes → Conta e backup passam a priorizar Entrar ou criar Conta Miau quando o fluxo central estiver habilitado. O navegador oferece Google ou e-mail; uma única sessão de acesso atende cadastro e login. O formulário legado permanece em Outras opções de acesso, e o uso offline continua opcional. O retorno válido usa o mesmo primeiro backup/restauração, sem sobrescrever dados. Enquanto as flags de segurança permanecem desligadas, a interface antiga permanece funcional. Não ativar o APK antes do teste real de consentimento e acesso aos dados.
