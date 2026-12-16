# Proteção OAuth em produção

16/12/2026: migração miau_oauth_pilot_guard_disabled aplicada no projeto miau-apps. Antes da aplicação, o candidato revisado foi executado em transação revertida no esquema real, com 19 políticas e testes de claims fictícios. Após aplicação: 19 políticas restritivas, hook pre_request configurado, cliente Android registrado na lista privada com enabled=false, zero clientes habilitados. Teste SQL pós-aplicação confirmou login direto permitido e OAuth bloqueado. Não houve leitura ou alteração de backups reais.

O servidor OAuth foi habilitado pela proprietária, mas o portal e a flag do APK permanecem desativados. A migração não prova que o gateway HTTP, tokens reais ou todas as funções Edge estão validados. Antes de habilitar o cliente: revisar/implantar os candidatos Edge, validar JWT e consentimento reais, RLS/Storage/RPC, e-mail/Google, App Links e rollback. O registro de clientes não contém segredo.

Para suspender o piloto, manter enabled=false no registro privado e flags do portal/APK desligadas. Não remover políticas existentes. Não executar novamente oauth-pilot-staging.sql na produção.
