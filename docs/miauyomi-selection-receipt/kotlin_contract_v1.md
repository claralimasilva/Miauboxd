# Contrato versionado para o cliente Kotlin (`Miauyomi` #38) — v1

Este documento especifica o contrato HTTP/RPC **exato e versionado** entre o
cliente Android `Miauyomi` (#38) e o backend candidato definido em
[`hosted_history_candidate.sql`](hosted_history_candidate.sql).

> **Estado:** candidato desligado (`MIAUYOMI_CHAPTER_HISTORY_ENABLED=false` e
> gate do writer `enabled=false`). Nenhuma ativação, SQL hospedado, URL privada,
> página lida ou enumeração da biblioteca é autorizada por este contrato.

## 1. Regras gerais de autenticação e transporte

- Todas as rotas são `POST /rest/v1/rpc/<nome>` sobre HTTPS (em testes locais,
  PostgREST loopback).
- Cabeçalhos obrigatórios: `Authorization: Bearer <access_token OAuth>` e
  `Content-Type: application/json`.
- O JWT precisa conter `role=authenticated`, `sub` (owner UUID), `client_id` e
  `session_id` válidos, e `miau_oauth_private.app_allowed('miauyomi') = true`.
- Rotas de leitura do app `Miauboxd` (`history_v1`, `chapters_v1`,
  `work_consent_v1`, `diary_v1`) exigem `app_allowed('miauboxd')` e recusam
  tokens do `Miauyomi` com `403`.
- Todas as mutações e leituras de catálogo serializam sob o lock consultivo da
  conta (`miauboxd_private.lock_miauyomi_progress`).
- Códigos HTTP esperados:
  - `200`: operação concluída (ou retry idempotente aceito).
  - `400`: parâmetro inválido (`invalid_parameter_value`), campo proibido
    (ex.: `url`, `pages`, `recorded_at`), tamanho/formato fora do limite.
  - `401`: sessão ausente/inválida.
  - `403`: escopo OAuth errado (`app_allowed` falso) ou sessão desconhecida.
  - `409` (`PT409`): vínculo retirado/inativo, revisão CAS divergente,
    consentimento revogado, lote/página conflitante, sessão divergente do
    início do lote, digest/contagem incompatíveis ou gate desligado.

## 2. Desvinculação segura (tombstone)

### `POST /rpc/miauboxd_miauyomi_retire_link_v1`

Retira um vínculo existente gravando `retired_at` no servidor sob o lock da
conta e sessão OAuth do `Miauyomi`.

- **Funciona mesmo se a obra foi excluída do Miauboxd, consentimento revogado
  ou gate desligado.**
- Remove quaisquer lotes de catálogo não finalizados (`finalized_revision is null`)
  associados ao `link_id`.
- Reenvio para o mesmo `p_link_id` já retirado é **idempotente** (`200 true`) e
  **nunca** afeta um vínculo mais recente.
- A unicidade `(user_id, work_key, generation)` vale apenas para vínculos ativos
  (`retired_at is null`). Para revincular, gere um **novo recibo** e confirme via
  `miauboxd_miauyomi_confirm_link_v2`, obtendo um **novo `link_id` UUID**.
- Todos os RPCs ativos (`read_link_v1`, `record_chapter_v1`,
  `catalog_state_v1`, `catalog_begin_v1`, `catalog_page_v1`,
  `catalog_finalize_v1`, `confirm_link_v2`) recusam vínculos retirados com `409`.

**Corpo:**
```json
{
  "p_link_id": "uuid-do-vinculo"
}
```
**Resposta `200`:** `true`

## 3. Importação em staging com CAS (catálogo + já lidos)

O catálogo é importado por obra confirmada (`p_link_id` ativo) em 4 etapas:
`state` → `begin` → `page` (0..`page_count - 1`) → `finalize`.
**Nada fica visível no Miauboxd antes do `finalize` atômico.**

### 3.1 `POST /rpc/miauboxd_miauyomi_catalog_state_v1`

Consulta a revisão atual do catálogo publicado para o vínculo ativo.

**Corpo:**
```json
{ "p_link_id": "uuid-do-vinculo" }
```
**Resposta `200`:**
```json
{
  "catalog_revision": 0,
  "total_chapters": 0,
  "manifest_digest": null
}
```

### 3.2 `POST /rpc/miauboxd_miauyomi_catalog_begin_v1`

Inicia (ou repete de forma idempotente) um lote em staging vinculado à sessão
(`client_id`, `session_id`).

**Limites:**
- `p_expected_revision`: inteiro `>= 0` (CAS contra `catalog_revision` atual).
- `p_total_chapters`: `0..50000`.
- `p_page_count`: `0..500`. Se `total == 0`, `page_count` deve ser `0`.
  Caso contrário, `page_count == ceil(total_chapters / 100)`.
- `p_manifest_digest`: SHA-256 hex minúsculo (64 caracteres).
- Repetição com o mesmo `p_batch_id` e manifesto/sessão idênticos retorna `200`
  com o estado atual. Manifesto ou sessão diferentes retornam `409`.
- Iniciar um novo `p_batch_id` com `p_expected_revision` válido descarta lotes
  anteriores não finalizados daquele vínculo.

**Corpo:**
```json
{
  "p_link_id": "uuid-do-vinculo",
  "p_batch_id": "uuid-v4-do-lote",
  "p_expected_revision": 0,
  "p_total_chapters": 105,
  "p_page_count": 2,
  "p_manifest_digest": "64-hex-sha256"
}
```
**Resposta `200`:**
```json
{
  "batch_id": "uuid-v4-do-lote",
  "current_revision": 0,
  "finalized_revision": null
}
```

### 3.3 `POST /rpc/miauboxd_miauyomi_catalog_page_v1`

Envia uma página limitada e idempotente do lote.

**Regras e limites estritos:**
- `p_page_index`: `0 <= p_page_index < page_count`.
- `p_items`: array JSON com até `65536` bytes UTF-8 e `1..100` itens:
  - páginas intermediárias: exatamente `100` itens;
  - última página: `p_page_index * 100 + length == total_chapters`.
- **Somente** as chaves permitidas por item (qualquer chave extra como `url`,
  `pages`, `recorded_at`, `source` retorna `400`):
  - `position` (integer, obrigatório): exatamente `p_page_index * 100 + idx`.
  - `chapter_key` (string, obrigatório): `^[0-9a-f]{64}$`, único na página e
    no lote inteiro.
  - `chapter_label` (string, obrigatório): `1..160` caracteres, não vazio após
    trim, sem caracteres de controle (`[:cntrl:]`).
  - `chapter_number` (number ou `null`, opcional): finito, `0..1000000000`.
  - `is_read` (boolean, obrigatório): snapshot importado (sem data!).
- Reenvio da mesma página com digest normalizado idêntico retorna `200 true`.
  Conteúdo alterado na mesma página retorna `409`.
- Sessão diferente da que abriu o lote retorna `409` (`403` se sessão inválida).

**Corpo:**
```json
{
  "p_link_id": "uuid-do-vinculo",
  "p_batch_id": "uuid-v4-do-lote",
  "p_page_index": 0,
  "p_items": [
    {
      "position": 0,
      "chapter_key": "0000000000000000000000000000000000000000000000000000000000000001",
      "chapter_label": "Capítulo 1",
      "chapter_number": 1,
      "is_read": true
    }
  ]
}
```
**Resposta `200`:** `true`

### 3.4 `POST /rpc/miauboxd_miauyomi_catalog_finalize_v1`

Valida integridade completa sob o lock da conta e publica atomicamente
`catalog_revision = expected_revision + 1`.

- Confere: vínculo ativo, mesma sessão (`client_id`, `session_id`),
  `current_rev == batch.expected_revision`, quantidade exata de páginas,
  contagem total, chaves/posições únicas e contíguas `0..total-1`, e
  `computed_digest == batch.manifest_digest`.
- Reenvio após já finalizado retorna `200` com o mesmo `catalog_revision`.
- **Não** cria registros em `miauyomi_chapter_reads`, **não** inventa datas e
  **não** gera itens no Diário nem notificações.
- Remove as páginas de staging após publicar.

**Corpo:**
```json
{
  "p_link_id": "uuid-do-vinculo",
  "p_batch_id": "uuid-v4-do-lote"
}
```
**Resposta `200`:**
```json
{
  "catalog_revision": 1,
  "total_chapters": 105
}
```

## 4. Cálculo canônico do `manifest_digest`

1. Ordene os itens por `position` crescente (`0..total_chapters - 1`).
2. Para cada item, monte a linha UTF-8:
   ```text
   <position>|<chapter_key>|<1 se is_read senão 0>|<num_milli ou vazio>|<sha256_hex(chapter_label_utf8)>
   ```
   onde `num_milli` é `""` quando `chapter_number == null`, ou
   `round(chapter_number * 1000)` como inteiro decimal (ex.: `2.5` → `"2500"`).
3. Junte as linhas com `\n` (sem `\n` final). Para catálogo vazio, use `""`.
4. Calcule `SHA-256` em UTF-8 e codifique em hexadecimal minúsculo (64 chars).

Referência Kotlin (conceitual):
```kotlin
fun manifestDigest(items: List<CatalogItem>): String {
    val lines = items.sortedBy { it.position }.joinToString("\n") { item ->
        val num = item.chapterNumber?.let { kotlin.math.round(it * 1000.0).toLong().toString() } ?: ""
        val labelHash = sha256Hex(item.chapterLabel.toByteArray(Charsets.UTF_8))
        "${item.position}|${item.chapterKey}|${if (item.isRead) "1" else "0"}|$num|$labelHash"
    }
    return sha256Hex(lines.toByteArray(Charsets.UTF_8))
}
```

## 5. Eventos novos de leitura vs snapshot importado

| Origem | RPC | Tabela | `recorded_at` | Diário / notificações |
| --- | --- | --- | --- | --- |
| Snapshot importado (`is_read: true`) | `catalog_begin/page/finalize_v1` | `miauyomi_catalog_chapters` | Sempre `null` | **Nunca** entra |
| Evento novo de leitura concluída | `miauboxd_miauyomi_record_chapter_v1` | `miauyomi_chapter_reads` | Timestamp real do servidor (`clock_timestamp()`) | Elegível (somente recibos reais) |

Na projeção `miauboxd_miauyomi_chapters_v1`, um capítulo aparece como:
- `read_source: "event"` (com `recorded_at` real) se existir recibo;
- `read_source: "imported"` (com `recorded_at: null`) se veio marcado no snapshot;
- `read_source: "unread"` (com `recorded_at: null`) se pendente.

## 6. Matriz de tratamento recomendada no Kotlin (#38)

| Situação | Resposta HTTP | Ação do cliente |
| --- | --- | --- |
| `catalog_begin` / `page` / `finalize` com `409` por revisão | `409` | Recarregar `catalog_state_v1`, gerar novo `batch_id` apenas quando explícito/consistente. |
| `409` por vínculo retirado ou consentimento revogado | `409` | Interromper envio, limpar estado de staging local; nunca tentar recriar vínculo sozinho. |
| Erro de rede ou timeout durante `page` | — | Repetir a mesma página com o mesmo `batch_id` e payload (idempotente). |
| Usuário desvincula obra (mesmo excluída no Miauboxd) | `200` | Chamar `retire_link_v1` e apagar vínculo local; manter histórico local do Miauyomi intacto. |
