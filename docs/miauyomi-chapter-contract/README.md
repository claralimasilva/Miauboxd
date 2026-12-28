# Conta Miau · vínculo e leitura individual do Miauyomi

Contrato candidato para PostgreSQL 17 e PostgREST. A consulta individual do
[#221](https://github.com/claralimasilva/Miauboxd/pull/221) fornece a ficha
selecionada. O fluxo Android do
[#235](https://github.com/claralimasilva/Miauboxd/pull/235) continua abrindo a
obra e oferecendo busca e cadastro local.

## Contrato HTTP para Kotlin

Envie `POST /rest/v1/rpc/<função>`, `Content-Type: application/json`,
`Authorization: Bearer <JWT OAuth Conta Miau>` e o cabeçalho `apikey` público do
projeto. O servidor identifica conta, cliente e sessão pelo JWT assinado e
confirma a autorização no registro OAuth. A URL externa tem o prefixo
`/rest/v1`; o hook PostgREST recebe `/rpc/<função>`.

| Função | Cliente OAuth | Corpo | HTTP 200 |
| --- | --- | --- | --- |
| `miauboxd_miauyomi_progress_consent_v1` | Miauboxd | `{"p_enabled":true}` ou `{"p_enabled":false}` | Booleano com o estado confirmado |
| `miauboxd_miauyomi_confirm_link_v1` | Miauyomi | `p_work_key`, `p_selection`, `p_catalog_id` opcional | String JSON com o UUID do vínculo |
| `miauboxd_miauyomi_record_chapter_v1` | Miauyomi | `p_link_id`, `p_chapter_key`, `p_chapter_label` | `true` para capítulo gravado ou já registrado |

1. A pessoa ativa o envio de leitura no Miauboxd. Por padrão ele fica
   desativado. O consentimento do #221 cobre consulta. A autorização para
   vincular e enviar leitura é separada e pode ser revogada a qualquer momento.
   A revogação bloqueia novas gravações e mantém o histórico. Se a pessoa
   reativar o envio, os vínculos ainda válidos voltam a funcionar.
2. No Miauyomi, a pessoa escolhe uma ficha retornada pelo #221 e confirma o
   vínculo. Se a busca vier truncada (`more_candidates=true`), peça que refine a
   consulta. Com zero resultados, o fluxo Android do #235 pode continuar. Para
   confirmar uma obra recém-cadastrada, ela precisa aparecer na consulta
   individual depois de salva e sincronizada pelo fluxo existente.
3. Envie `p_selection` com os sete campos abaixo, copiando valores e enviando
   explicitamente os nulos. Com `kotlinx.serialization`, use
   `explicitNulls = true` e `encodeDefaults = true` ou monte um `JsonObject`.
   Se a consulta usou um único ID oficial, envie esse ID em `p_catalog_id`.
   Para busca por título, omita o campo ou envie `null`.

```json
{
  "p_work_key": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
  "p_catalog_id": "anilist:manga:70",
  "p_selection": {
    "record_id": "mal:manga:42",
    "title": "Same Title",
    "author": "A",
    "source": "AniList",
    "publisher": "Publisher",
    "language": "pt",
    "release_year": "2020"
  }
}
```

4. Persista o UUID devolvido ao lado da conta e da identidade local da obra.
   Gere e persista uma chave opaca de 64 caracteres hexadecimais minúsculos
   para a obra e outra para o capítulo. Use SHA-256 sobre uma tupla JSON UTF-8
   com o ID da extensão e o identificador estável da obra na origem. Para
   capítulos, acrescente à mesma tupla o identificador estável do capítulo.
   Calcule no dispositivo e preserve as chaves nos retries. Use o número do
   capítulo apenas no rótulo, que aceita de 1 a 160 caracteres.
5. Quando um capítulo for marcado como lido dentro da obra vinculada, envie
   seu UUID de vínculo e a chave já determinada para o capítulo. Capture
   conta e obra antes da chamada, descarte a resposta se o contexto mudar e
   suspenda a fila em caso de logout, troca de conta ou revogação.
   O servidor atribui a data da primeira gravação.

```json
{
  "p_link_id": "30000000-0000-4000-8000-000000000001",
  "p_chapter_key": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
  "p_chapter_label": "Capítulo 12.5"
}
```

Para `400`, corrija o payload. Para `401/403`, pause e solicite sessão ou
consentimento. Para `409`, pause o vínculo e ofereça nova consulta específica.
Vínculos cuja edição mudou ou foi removida ficam bloqueados. Esta versão
mantém a associação original e os capítulos já recebidos. Para timeout ou
erro transitório, repita a operação com as mesmas chaves sob a mesma conta,
com recuo. Uma repetição de confirmação retorna o mesmo UUID. Uma repetição
de capítulo mantém o primeiro rótulo e a primeira data.

## Persistência e validação

O servidor usa a chave de conta e app para ler a projeção privada de livros
já usada pelo #221 e verifica apenas o `record_id` escolhido. Um ID duplicado,
ficha ausente ou projeção desatualizada gera `409`. O servidor grava o vínculo
e o capítulo em tabelas privadas dedicadas. O livro, sua edição, o progresso
existente e o histórico local ficam intactos. Cada leitura é independente por
vínculo e chave do capítulo. Identificadores diferentes de extensões podem
representar o mesmo capítulo e ficam separados. O contrato só recebe eventos
e devolve confirmações, sem rota de leitura do histórico.

A transação de revogação usa a mesma trava por conta que as gravações. Com o
isolamento `READ COMMITTED` do PostgREST, um envio que chega após a revogação
confirmada vê o consentimento desativado. Os testes usam PostgreSQL 17
descartável, dois titulares fictícios e JWTs assinados com chave aleatória
local. O SQL candidato fica fora de migrations. A ativação real depende da
revisão do hook gerenciado, limites de requisição por conta no gateway,
integração do consentimento no Miauboxd e validação do cliente Kotlin.
