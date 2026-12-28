# Projeção de monitoramento: um vínculo confirmado

Candidato exclusivamente descartável, fora de migrations e desativado no gateway real.
Depois de confirmar individualmente o vínculo em `confirm_link_v2`, o cliente
pode consultar `POST /rpc/miauboxd_miauyomi_read_link_v1` com apenas
`{"p_link_id":"<UUID do vínculo>" }`. Não aceita título, ID de catálogo,
conta, lista, paginação ou parâmetros de filtro. A identidade da conta/cliente
OAuth/sessão vem do JWT verificado. Revogação, época de consentimento, edição e
geração são verificadas sob o lock já usado pelo #240; vínculo inexistente ou
obsoleto responde 409 sem revelar outra ficha, e autorização ausente responde 403.
Leitura não muda vínculo, capítulo, status ou backup. Não implementa esta rota
na versão publicada.

## Objeto de retorno (exemplo sintético)

```json
{"title":"Same Title","status":"active","rating_5":4.5,
 "linked_chapter_reads":2,"total_chapters":null,"started_at":null,"completed_at":null}
```

- `title`: título da ficha selecionada, já validado no contrato #238.
- `status`: valor salvo da ficha Miauboxd (planned, active, completed, paused,
  dropped); sem valor compatível, null. Não deriva de percentual ou páginas.
- `rating_5`: nota pessoal salva, >0 até 5; zero é sem nota, valores ausentes
  ou inválidos são null. Não usa nota de catálogo.
- `linked_chapter_reads`: quantidade de chaves de capítulos efetivamente
  aceitas no **vínculo específico**, sem duplicar retries; zero significa
  nenhum recibo nesse vínculo, não que a pessoa nunca leu capítulos. Null
  se exceder o teto de 100.000; não é último número lido e não equivale ao
  total de capítulos lidos manualmente ou em outros rastreadores.
- `total_chapters`, `started_at`, `completed_at`: null. A ficha atual não
  prova esses dados. `progress`/`total` do tipo book são páginas; a
  quantidade de catálogo aparece em texto de platform (ex. "200 cap.").
  O histórico genérico e o horário de recebimento de um capítulo não
  comprovam data de início ou fim. O rótulo livre de capítulo também não
  prova um número nem a ordem real de leitura. Não envie percentuais nem
  mostre esses valores como se fossem dados faltantes calculados.

Fontes em código: `supabase/sql/batch_60_books_backup_compat.sql` (sidecar
por titular); `lib/library.dart` (status, progresso em páginas),
`lib/library_codec.dart` (campos serializados), `lib/manga_catalog.dart`
(rótulo textual de capítulos) e `lib/entry_dialogs.dart` (nota pessoal de 5).
As tabelas privadas de recibos são do candidato #238/#240. O #242 usa uma
projeção em memória para a ficha/Diário, sem adapter de produção: esta
consulta não prova que o capítulo está visível no aplicativo publicado.

A função usa papel dedicado NOLOGIN/NOBYPASSRLS, grant somente de leitura
para as colunas necessárias, não expõe linhas brutas, e consulta no máximo
uma ficha em sidecar já limitado (11 MiB/20.000 entradas), e no máximo
100.001 chaves aceitas daquele vínculo. A fixture reutiliza o substituto
sintético de geração do #240; a geração do writer existente permanece
NULL, portanto **o fluxo real não confirma vínculo nem lê esta projeção**.
O limite de frequência por conta/cliente/vínculo, Auth real em staging,
verificação do writer e consumo na UI dependem de revisão futura, sem
ativar a rota real aqui.

`test_receipt.py` exercita o RPC com JWT sintético e HTTP loopback: default
OFF, vínculo inexistente/autorização/conta errada, status/nota, recibos
deduplicados, total/datas indisponíveis, revogação/épocas, geração/edição
e privilégios. Não foram executados PG17/PostgREST neste executor; somente
o workflow descartável existente deve executá-los.
