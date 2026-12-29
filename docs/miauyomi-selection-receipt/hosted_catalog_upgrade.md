# Candidato de atualização do catálogo hospedado

Este arquivo é distinto de `hosted_history_candidate.sql`, que instala todo o contrato num banco descartável. O banco hospedado já contém history/diary/consent e o piloto restrito. O inventário de 29/12 confirmou que as seis RPCs novas ainda não existem; a restrição existente de vínculo é UNIQUE(user_id, work_key, generation), e não a restrição do contrato inicial.

`hosted_catalog_upgrade.sql` faz a transição transacional, exige o gate desligado, preserva vínculos/recibos/consentimentos, acrescenta tombstones e catálogo, atualiza as definições existentes e estende o gate com `rollout_enabled=false`. Não executa em produção no CI. A configuração do piloto é preservada enquanto OFF. Os perfis anon/authenticated/service_role não recebem novos privilégios diretos nas tabelas; as RPCs autenticadas passam pelo guard OAuth, pelo lock e pelo escopo da conta. Apenas as RPCs novas necessárias são adicionadas ao guard.

`hosted_history_before_catalog_fixture.sql` é a cópia histórica do contrato anterior (fonte Git: 84834e20a4e9199a863eca13237534c31955599b), exclusivamente para o teste de upgrade, não um novo script de implantação. A prova PG17/PostgREST começa nesse contrato e no piloto antes da atualização; grava um vínculo e recibo sintéticos, testa rejeição do upgrade com gate ligado, preservação dos registros, isolamento entre duas contas, novo catálogo, revogação e desligamento.

Antes da execução autorizada em ambiente real:
1. Conferir novamente o catálogo de funções, constraints, ACL/RLS, perfis OAuth e dados agregados. Registrar definições anteriores e estado do gate em local privado. Parar se houver divergência não coberta ou algum erro.
2. Desligar o gate com escopo conhecido, manter clientes atuais e aplicar apenas o delta já aprovado, em transação. Verificar tabelas, funções, permissões e preservação de registros. Não reinstalar o candidato completo.
3. Verificar rotas com sessão autenticada de teste, inclusive erro para conta/app incorreto. Reativar somente escopo de teste primeiro. Confirmar catálogo inicial, capítulo real e desvinculação; nenhum recibo histórico inventado.
4. Para o lançamento público opt-in, validar as versões oficiais que chamam esse contrato; alterar explicitamente a configuração global de modo que `rollout_enabled=true` e os parâmetros do piloto sejam nulos. Consentimento individual permanece obrigatório. O gate pode ser desligado novamente sem apagar dados; não voltar para versões antigas de funções sem avaliar transações já concluídas.

Sem criação de nova infraestrutura, nenhum segredo externo, nenhum SQL hospedado, build assinado ou ativação neste candidato.
