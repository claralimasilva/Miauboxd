# Recibo opaco de seleção do Miauyomi (candidato, não implantado)

Liga a consulta individual do
[#221](https://github.com/claralimasilva/Miauboxd/pull/221) à confirmação de
vínculo do [#238](https://github.com/claralimasilva/Miauboxd/pull/238). Roda só
em PostgreSQL 17 descartável com dados sintéticos. A integração continua
desativada: o SQL está fora das migrations e os consentimentos começam
desligados.

**A confirmação está bloqueada.** O writer atual não comprova a geração da
edição, então a confirmação responde `409 Monitor edition generation unproven`
e nenhum vínculo ou capítulo é gravado.

## Contrato

`POST /rest/v1/rpc/<função>`, com JWT OAuth do cliente Miauyomi.

| Função | Corpo | Resposta |
| --- | --- | --- |
| `miauboxd_miauyomi_match_v2` | `p_work_key` e os campos do `match_v1` | As linhas do `match_v1`, mais `selection_receipt` e `receipt_expires_at` |
| `miauboxd_miauyomi_confirm_link_v2` | `p_receipt`, `p_work_key` | UUID do vínculo |

O `match_v2` chama o `match_v1`, com a mesma validação e a mesma cota de 20
consultas por minuto e 100 por dia. Ele exige os dois consentimentos, o de
consulta e o de envio de leitura.

A confirmação `confirm_link_v1` do #238 é removida. Ela aceitava `record_id` e
campos de seleção montados pelo cliente.

## O que o recibo vincula

O recibo são 64 caracteres hexadecimais aleatórios. O banco guarda apenas o
SHA-256 dele, numa tabela privada, junto de:

| Vínculo | Origem |
| --- | --- |
| Conta, cliente OAuth e sessão | JWT verificado |
| Obra | `p_work_key` e o `record_id` devolvido pela consulta |
| Edição | Hash dos campos de edição, IDs de catálogo e ISBN |
| Geração | `miauyomi_edition_generation`, hoje sempre nula |
| Validade | 5 minutos |

Cada recibo e vínculo guarda a época de ambos os consentimentos. Os dois RPCs de consentimento usam o mesmo lock por conta. Desativar e reativar invalida definitivamente recibos e vínculos anteriores; um enable repetido sem mudança mantém a época. Vínculo antigo permanece registrado e não é substituído silenciosamente: a interface de desvinculação/revínculo explícito ainda precisa ser implementada sem apagar histórico. Revogação OAuth e restauração hospedada continuam fora da prova.

Registro com ID duplicado, ou alterado durante a consulta, volta sem recibo.
Recibo desconhecido, alheio, vencido ou desatualizado tem a mesma resposta.

**Repetição:** o mesmo recibo, na mesma sessão e obra, devolve o mesmo vínculo
enquanto não vencer, para cobrir retry após timeout. Ele não recria um vínculo
removido. Uma nova consulta da mesma obra invalida os recibos ainda não usados,
inclusive os de outra sessão da conta.

O recibo é uma credencial curta: o cliente não deve gravá-lo em log nem em
disco.

## Por que a geração não pode ser comprovada

- As fichas do sidecar não têm campo de geração nem identificador de edição.
- `miau_backups.revision` vale para o backup inteiro. O trigger que a
  incrementa não está versionado no repositório.
- `authenticated` tem `INSERT`, `UPDATE` e `DELETE` diretos em
  `miauboxd_private.backup_books`, sem passar pela revisão.
- O hash prova o conteúdo, não a continuidade: uma ficha removida e recriada
  igual produz o mesmo hash. O teste reproduz esse caso.

Para liberar a confirmação, o writer precisa gravar uma geração por ficha que
mude em toda alteração de edição, sobreviva à exclusão e recriação, cubra todas
as escritas no sidecar e nunca volte a um valor anterior. Só então
`miauyomi_edition_generation` pode devolver um valor. Isso é uma mudança de
armazenamento, fora deste candidato.

## Testes

O workflow `miauyomi-selection-receipt.yml` roda `fixture.sql` e
`test_receipt.py` com PG17, PostgREST e JWTs sintéticos.

O teste primeiro confere o bloqueio com o candidato intacto. Depois aplica
`synthetic_generation.sql`, um substituto de teste que finge haver geração,
para exercitar validade, repetição e vínculos. **Esse arquivo não comprova nada
sobre o writer real e não deve ser aplicado fora do banco descartável.**

## Limites e pendências

- Auth e PostgREST gerenciados, staging, produção e cliente Kotlin não foram
  testados.
- A consulta com recibo lê o sidecar uma vez a mais por linha devolvida, até
  cinco. Falta medir com uma biblioteca sintética grande.
- Recibos vencidos são apagados na consulta seguinte da conta.
- O `match_v1` continua disponível e não emite recibo.
- Continuam valendo as pendências do #221 e do #238.
