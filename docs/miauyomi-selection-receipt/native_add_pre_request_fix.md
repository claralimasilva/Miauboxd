# Correção da guarda do monitorador nativo

Após a ativação do beta geral, a verificação de sessão no RPC nativo respondeu
HTTP 200, mas a função Edge respondeu 503 antes de chamar prepare/commit.
Os eventos agregados mostraram 403 no RPC service-only miau_catalog_reserve e
SQLSTATE 42501 na função app_allowed. A reserva e a tabela de quota mantêm
as permissões corretas. A causa é a expressão plana do lock em pre_request,
antes do retorno para JWTs sem client_id: a verificação de EXECUTE ocorre ao
planejar a expressão, mesmo quando a rota não é /miau_backups.

Aplicar somente após revisão e aprovação explícita de produção:
`native_add_pre_request_fix.sql`. Antes: MD5 da definição completa
`a52f4467a9a57e5fc65fa510999bb89a`; depois, previsto por substituição de
um único bloco: `ef9b50c830e1df12b195fc781ff6530b`. O script falha fechado
se o hash, anchor, owner ou ACL não corresponder. O lock continua o mesmo,
incluindo usuário legado autenticado sem client_id. Nenhum papel ganha
EXECUTE de app_allowed; nenhuma flag de beta, dados, RPC de vínculo, catálogo,
cache, quota ou função Edge é modificada.

O teste descartável PG17/PostgREST usa o batch_54 real, JWT service somente
do fixture, prova 403 antes e reserva bem-sucedida + quota esgotada depois,
com acessos negados e lock exato para OAuth/legado. A variante sintética
substitui apenas os dois fingerprints pelo baseline do fixture. A mesma
matriz native já existente executa o teste; nenhum novo workflow.

Rollback emergencial, somente com aprovação: inverter a substituição de
um único bloco se o hash atual ainda for exatamente o hash pós-correção,
verificar o hash original e manter ACL/owner intactos. Não apagar nada,
não reverter as migrações de proteção e não mudar gates. Reverter esta
correção reintroduz a falha de serviço, portanto preferir correção adiante.
