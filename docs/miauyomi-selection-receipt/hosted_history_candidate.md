# Monitoramento individual por ficha

Após o writer candidato, `hosted_history_candidate.sql` acrescenta
`POST /rpc/miauboxd_miauyomi_work_consent_v1` e mantém a RPC de histórico.
O cliente OAuth do Miauboxd pode consultar o estado com `p_enabled` ausente
ou autorizar e revogar com `true` e `false` e `p_expected_revision` igual à
revisão observada na resposta de estado (`state`, `revision`). As duas RPCs conferem a Conta
Miau, o gate e a identidade da edição gravada pelo writer. Uma ficha local
ainda não sincronizada ou com identidade divergente recebe 409.

Autorizar habilita as permissões de busca e registro de capítulos da Conta
Miau e limita o acesso a esta obra. O vínculo ainda precisa ser confirmado
no Miauyomi pelo fluxo de recibo existente. A revogação retira a autorização
da ficha em uma transação protegida pelo mesmo lock das RPCs de vínculo e
capítulo. A revogação conserva um registro desativado e uma nova revisão.
O CAS inclui a geração e as revisões/estados das permissões da conta; intenção
atrasada retorna 409 sem alterar nada. O cliente atualiza apenas o estado e
exige uma nova decisão explícita, sem repetir a mutação. Reautorizar gera uma
autorização diferente e exige novo vínculo.
Revogar uma das permissões da conta invalida também as autorizações de obra
existentes. Habilitar novamente uma permissão da conta exige nova autorização
por ficha.

Os recibos antigos de seleção e os vínculos históricos são preservados no
banco. O Miauboxd continua mostrando ao titular até 100 capítulos da mesma
geração da ficha, deduplicados por chave, também após revogar ou vincular de
novo. A data corresponde ao registro no servidor. Em outra geração, edição
ou conta, a consulta de histórico exige a identidade correspondente. O recibo aceita opcionalmente `p_chapter_number` (double precision finito,
não negativo, podendo ser fracionário); valores desconhecidos ficam nulos.
O primeiro recibo mantém data, rótulo e número em tentativas seguintes.
O resumo da ficha mostra o maior número aceito na geração atual da obra e
o último rótulo registrado, mesmo quando o maior número está fora dos 100
recibos visíveis. O Diário continua apresentando somente recibos existentes.
O endpoint `read_link_v1` retorna também `max_chapter_number` nulo ou numérico
para o vínculo ativo, separado da contagem limitada de recibos.
Não se deduz número pelo rótulo, nem se marcam lacunas como lidas.
O progresso manual, o leitor e seu histórico continuam independentes.

O painel Flutter usa `MiauCloud` e carrega ao abrir a ficha da obra; expandir a seção ou atualizar permite uma nova consulta individual.
As alterações exigem confirmação e o status vem do servidor. Tanto
`MIAUYOMI_CHAPTER_HISTORY_ENABLED` quanto o gate do writer começam desativados.
O workflow existente de writer testa o conjunto em PG17/PostgREST descartável.

## Catálogo de capítulos por vínculo e desvinculação segura

- **Desvinculação (`miauboxd_miauyomi_retire_link_v1`):** grava o tombstone `retired_at` no vínculo sob o lock da conta e sessão OAuth do Miauyomi, sem exigir que a ficha ainda exista no Miauboxd. Reenvios sobre um UUID já retirado são idempotentes e nunca afetam um vínculo mais recente. A unicidade `(user_id, work_key, generation)` aplica-se apenas a vínculos ativos (`retired_at is null`), permitindo novo vínculo explícito com novo recibo e novo UUID. Todos os RPCs ativos recusam vínculos retirados.
- **Catálogo em staging com CAS (`catalog_state_v1`, `catalog_begin_v1`, `catalog_page_v1`, `catalog_finalize_v1`):** recebe o manifesto com `batch_id`, revisão esperada (`expected_revision`), contagem total e digest canônico, seguido por páginas limitadas (até 100 itens por página) e idempotentes contendo apenas posição original, chave de capítulo, rótulo, número opcional e marcação booleana `is_read` (sem URLs, sem páginas lidas e sem datas). Nenhuma alteração fica visível antes do `finalize` atômico sob o lock existente.
- **Gaveta Capítulos (`miauboxd_miauyomi_chapters_v1`):** projeta ao titular os capítulos na ordenação original sob revisão consistente (`p_expected_revision`), combinando o estado importado (sempre com `recorded_at = null`) e os recibos reais de `miauyomi_chapter_reads` (com `recorded_at` real), mantendo o Diário restrito apenas a recibos reais de eventos novos.

O contrato HTTP/RPC completo e versionado para o cliente Android (`Miauyomi` #38), incluindo cálculo canônico do `manifest_digest`, limites e matriz de erros, está em [`kotlin_contract_v1.md`](kotlin_contract_v1.md).
