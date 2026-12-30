# Miauyomi → Miauboxd: inclusão nativa individual v1 (proposta para implementação)

Base conferida: `0062a7eeb1fdbf3500e27913588476fbefa894a0` (#270, inclui #269).
**Candidato não implantado, não aprovado para produção.** Nenhuma autorização para executar RPC real,
SQL hospedado, ampliar o token, alterar gate ou compartilhar credenciais.
O fluxo atual de handoff Android permanece compatível; não é a solução desta
proposta.

## Diagnóstico reproduzível por leitura de código

- `docs/miauyomi-selection-receipt/candidate.sql`: `match_v2` emite recibo
  apenas para ficha de `backup_books` com geração conhecida e consentimentos
  ativos; `confirm_link_v2` exige esse recibo e a edição exata.
- `hosted_history_candidate.sql`: filtro adicional de consentimento individual
  na busca; `work_consent_v1` é exclusivo do cliente Miauboxd, exige
  `incarnation_id`, identidade assinada e revisão. Não pode ser chamado pelo
  OAuth Miauyomi.
- `supabase/sql/batch_60_books_backup_compat.sql`: o upload de backup inteiro
  é CAS, exclusivo de Miauboxd. Livros/quadrinhos ficam no sidecar privado
  `backup_books` com `position` e `entry`; o fetch reconstitui a ordem.
  Não conceder ao Miauyomi acesso a snapshot, sidecar, writer genérico ou
  sessão do Miauboxd.
- `lib/cloud_backup.dart`: sincronização automática usa base/digest/revisão
  conhecidos, merge de três vias e adiamento enquanto a ficha está em edição.
  Conta nova, divergência sem base ou conflito requer revisão, não sobrescrita.
- `supabase/functions/miau-catalog/index.ts`: provedores existentes são TMDB,
  OMDb, RAWG, IGDB, OpenCritic, GGDeals, ITAD; **não** há lookup AniList/MAL/Kitsu
  verificado nesse serviço. Reaproveitar infraestrutura de cache/cotas,
  não presumir que uma rota pública de mangá já existe.

## Fluxo de usuário

Adicionar rastreamento abre busca imediatamente, na tela nativa existente;
tocando num resultado público, mostra a obra e pedido explícito de
monitoramento desta obra. Ações nunca abrem o outro app. Pesquisa pública
não lista biblioteca privada; uma consulta pontual por identidade escolhida
pode sugerir fichas próprias. Se nenhuma existir, criar a obra escolhida.
Criar personalizada é ação separada, título já preenchido, autor/artista,
sinopse e gêneros editáveis. Sem capa privada, cookies, URL de fonte,
páginas, datas de leitura, arquivos, identidade externa inventada.
Ambiguidade: escolhas explícitas de registros existentes ou criar outra
obra/edição; título sozinho não prova identidade. Autorização concedida
só no botão de confirmação. Consentimento da conta inativo exige explicação
explícita no próprio diálogo; não habilitar por padrão, nem antes de salvar.
Após link, continuar `read_link_v1`, persistência local, catálogo paginado
e outbox de capítulos existentes. Não exibir sucesso antes do link validado.
Cancelar preserva rascunho local transitório e não grava nem vincula nada. O Android captura a geração local de sessão antes de cada envio e confere novamente a geração e o owner imediatamente após cada resposta, antes de exibir/aplicar qualquer resultado. Logout/troca de conta/sessão invalidam recibos, cancelam ações pendentes, não persistem resultados tardios nem reciclam tokens.

## Verificação pública, anterior ao preparo

Novo caminho restrito no Edge já existente:
`POST /functions/v1/miau-catalog`.

```json
{"provider":"anilist","path":"/manga/verify","params":{"id":"123"}}
```

`provider` exatamente `anilist | mal | kitsu`, `id` decimal positivo
canônico, sem zeros iniciais, até 10 dígitos; rejeitar chaves extras. Validar
JWT cliente Miauyomi, sessão e cota; não logar credenciais ou texto pessoal.
Uma consulta upstream por ID, host e campos fixos, sem URL arbitrária, sem
redirecionar para host diferente. AniList GraphQL fixo (Media: MANGA), MAL
Tenrai endpoint público `/v1/manga/<id>` conforme `lib/mal_catalog_api.dart`, Kitsu manga
endpoint oficial; implementar fixtures para cada provedor e verificar
identidade/tipo da resposta. Nenhuma sugestão de configuração paga.
Persistir projeção sanitizada em tabela/cache **somente gravável pelo
verificador servidor**, TTL <= 15 min, chave por provider/id, sem identidade
de proprietário nem credencial no cache. Decisão de consumo sempre
revalida TTL no momento de commit. Limites: título <=160 runes, créditos
autor/artista <=160 cada, sinopse <=2400, até 12 gêneros <=60 cada, capa
**somente** HTTPS pública de origem de imagens documentada do provedor,
sem URL privada/credenciais/query/fragmento; se incerta, omitir.
A resposta de verificação é `{provider,id,title,author,artist,synopsis,genres}` (strings, lista de strings; campos opcionais vazios), HTTP 200 somente depois da gravação do cache. Sem HTML interpretado, controles, bidi de controle ou caracteres Unicode
malformados; normalização e trimming canônicos. A resposta ao cliente
contém metadados públicos verificados (não contém recibo de vínculo).
Falha de verificação não vira criação pública nem resultado falso: ofereça
criação personalizada explícita, sem ID externo. A opção personalizada
funciona sem provedor.

## RPCs versionadas (não existem hoje)

Autorização: POST, JWT OAuth Conta Miau válido com `sub`, `role=authenticated`,
`client_id`, `session_id` e `app_allowed('miauyomi')`. Cada endpoint
valida rota exata, método, owner e sessão server-side e pega o lock existente
`pg_advisory_xact_lock(hashtextextended(owner::text,2587396104))`.
Pre-request allowlist amplia apenas as duas novas rotas específicas,
não `/miau_backups`, nem fetch/upload de Boxd, nem tabelas privadas.
Roles dedicadas NOLOGIN/NOINHERIT/NOBYPASSRLS, search_path vazio, grants
mínimos por coluna e RLS owner, sem uso direto pelos aplicativos. Um gate
específico para native add começa OFF, além dos gates existentes.

### Prepare: `miauboxd_miauyomi_prepare_add_v1`

```json
{"p_work_key":"<64 hex>","p_request_id":"<UUID v4>",
 "p_selection":{"kind":"catalog","provider":"anilist","id":"123"},
 "p_confirm_distinct":false,"p_enable_account_consent":false}
```

Ou:

```json
{"p_work_key":"<64 hex>","p_request_id":"<UUID v4>",
 "p_selection":{"kind":"custom","title":"Uma obra","author":"A","artist":"B","synopsis":"…","genres":["Drama"]},
 "p_confirm_distinct":false,"p_enable_account_consent":false}
```

Limites de rascunho iguais à projeção verificada; JSON <=16 KiB, schema
estrito, sem campos extras; `kind=custom` não aceita ID, capa, imagem,
datas, progresso, URL ou identificador de fonte. Créditos autor/artista
combinados em `bookAuthor` conforme editor de #269; não inventar campo
persistente. Seleção catalog/custom pode incluir `edition_qualifier` opcional, 1..80 runes, comparado somente à descrição exata normalizada de edição, formada por editora/idioma/ano públicos. Não aceita busca parcial ou URL.
`p_enable_account_consent` e `p_confirm_distinct` são booleanos
explícitos, default false. Se conta não autorizada: retornar
`account_consent_required` sem revelar ficha/alterar consentimento. O
cliente só pode retomar com true após consentimento informado no mesmo
diálogo; o flag de intenção fica ligado ao recibo, não grava nada no preparo.

Resposta:

```json
{"state":"ready","candidates":[
 {"receipt":"<64 hex>","title":"Obra","author":"Autor","edition":"…",
  "existing":false,"expires_at":"2026-01-01T00:00:00Z"}
]}
```

Estados: `ready | needs_choice | unavailable | account_consent_required`.
Em unavailable/account_consent_required usar `candidates:[]`. Só um
resultado ready; choice limitado a cinco registros escolhíveis, sem
`record_id`, sem capacidade de paginação/enumeração, sem dados de
biblioteca fora da seleção. Provedores públicos: usar identidade exata
verificada; não fundir registros por título; exibir escolha para múltiplos
registros exatos e homônimos. Custom: comparação normalizada apenas de
título exato (apóstrofos tipográficos/espaços conforme #269); não busca
por prefixo/texto parcial nem listas de IDs. Se existir homônimo, escolha
manual; distinção de edição em criação personalizada exige `p_confirm_distinct:true` depois da
confirmação explícita. A flag só é aceita se `kind=custom`; qualquer valor true
com `kind=catalog` retorna 400 antes da busca, mesmo com cache verificado.
Não criar duplicado do mesmo ID público comprovado.
Se houver mais de cinco, responder `{"state":"unavailable","reason":"refine_exact_edition","candidates":[]}`. Sem expor cinco entradas parciais ou permitir paginação. O UI permite informar qualificador exato editável; sem mutação silenciosa.
Limitar 20 consultas/min e 100/dia compartilhadas com match, cooldown
server-side. `ready` é preparo, nunca link. Exigir seleção consciente de
uma ficha quando houver mais de uma; nenhum fallback automático.

Recibos opacos de 64 caracteres hexadecimais (dois UUIDv4 aleatórios), somente hash SHA-256 armazenado, TTL 5 min,
vinculados a owner+client_id+session_id+work_key+request UUID, intenção
account e distinct, projeção sanitizada imutável (ou ID/incarnation/
edition hash/generation exatos selecionados), revisão parent observada
(inclusive ausência), épocas/revisões/estado dos consentimentos da conta,
revisão/estado do consentimento individual para existente. Revalidar
cota/gate; superseder recibos antigos **não consumidos** do mesmo request
ao re-preparar; nunca sobrescrever receipts consumidos. Sem log/arquivo.
Mesmo request preparado com payload diferente após commit retorna 409.
Higiene de rascunhos expirados sem reativar vínculos.

### Commit: `miauboxd_miauyomi_commit_add_v1`

```json
{"p_request_id":"<UUID v4>","p_work_key":"<64 hex>","p_receipt":"<64 hex>",
 "p_consent":true,"p_enable_account_consent":false}
```

Apenas `p_consent=true` após clique informado. `p_enable_account_consent`
deve coincidir com intenção do recibo. Nenhum outro campo aceito.

```json
{"state":"linked","link_id":"<UUID>","record_id":"<id>","title":"Obra"}
```

Única transação e mesmo lock do writer. Verificar receipt, gate, owner,
client, session, TTL, tipo, consentimentos, geração e CAS do parent.
Revalidar identidade pública do cache/TTL/digest e duplicidade. Se
`p_enable_account_consent=true` autorizado, ativar permissões atuais da
conta no mesmo lock/commit (épocas já capturadas; revogação concorrente
invalida; grants antigos não ressuscitam). Se false, não alterar estado
global. Grant individual da obra e geração exata, novo link UUID somente
após confirmar o estado atual. Caso link ativo da mesma chave seja de
outra edição, retornar 409; não substituir automaticamente. Se já for o
mesmo exato (sem tombstone), reaproveitar o UUID após confirmar e sem
duplicar histórico. Receipts consumidos não recriam link cancelado/retirado.
Retry com request+receipt+owner+session idênticos e link ativo devolve
mesmo resultado antes de testar revisão parent nova; não usar o retry
como nova autorização. Após expirado, não executar de novo; verificar
estado pelo fluxo normal e impedir duplicação pela chave já consumida.
Qualquer falha desfaz append, grant e link juntos.

HTTP: 400 esquema/tamanho inválido; 401 sessão inválida; 403 cliente
incompatível; 409 revogação, CAS, expiração, alvo alterado/retirado,
duplicata/conflito, gate inativo; 503 catálogo indisponível. Não revelar
existência de registro/recibo de outra conta por diferenças de erro.
UI mantém dados editáveis e pede nova escolha no 409, sem retry de
mutação não confirmada.

## Armazenamento: append, geração e cerca de ingestão

Não chamar writer v60 com token Miauyomi. A nova role restrita só
executa append de um registro derivado em servidor, lock compartilhado
com writer `hosted_writer_candidate.sql`. Reusar geração/trigger, não
inventar versão. MediaEntry canônico:
`id` único server-side (sufixo UUID), `incarnation_id` UUIDv4,
`kind:'book'`, `title`, `synopsis`, `bookAuthor`, `genres`,
`platforms:['Mangá']` (ou subtipo comprovado), `bookFanfic:false`,
`status:'planned'`, `progress:0`, `total:0`, `rating:0`, `history:[]`,
`externalIds/source` apenas derivadas do verificador público;
`sourceUrl/poster` vazios na custom. Confirmar serialização exata,
classificação de quadrinho e decode/encode Dart com fixture antes de
escrever. Não gravar campos vazios por cima de ficha existente; nenhuma
alteração de obra existente exceto consentimento/link.

Parent existente: manter payload byte-equivalente JSONB; sob lock,
validar schema, CAS, limite total 10MiB do backup reconstruído e posições
íntegras. Incrementar revisão pelo trigger genuine fazendo update de
payload inalterado com `where revision=observed`; verificar exatamente
uma linha. Append novo `{position:legacy.length+sidecar.length,entry}`,
preservando todos os objetos existentes e sua ordem. Se sidecar vazio,
criar sob o mesmo parent. Trigger reconcilia ledger por incarnation_id
e edição; obter hash/geração antes do grant/link. Não substituir
`entries` por JSON enviado pelo cliente.

Parent ausente: somente sob lock e CAS de **ausência**, inserir o
formato exato de `LibraryBackup.encode` e `cloudBackup._payloadOf`:
`{"library":{"format":"miauboxd-library","version":1,
"exportedAt":"<agora real UTC ISO8601>","entries":[]},"preferences":{}}`.
Não copiar segredos, inventar configurações, remover registro local,
nem tomar backup vazio por conflito como autorização. Se o parent surgir
concorrentemente, 409 sem alteração. Add target sidecar na mesma
transação, respeitando limite e gatilhos.

**Fence obrigatório para upload posterior:** CAS impede snapshot
obsoleto, mas um cliente anterior que leu a revisão atual ainda poderia
omitir a ficha inesperada. Manter ledger privado native_add_protection
(owner, record, incarnation, request, created_revision, tombstone), sem
cópia dos dados pessoais. O writer deve rejeitar omissão ou troca de
incarnation protegida mesmo com CAS atual, exceto remoção individual
explícita autenticada Boxd via recibo preciso owner/session/record/
incarnation/revisão observado, consumido na própria transação de upload.
Exclusão/restore intencional confirmados pelo usuário preservam
tombstone/generation, não ressuscitam vínculo. Um recebimento/ACK
simples não basta para eliminar a proteção: não concede a um cliente
antigo a possibilidade de apagar silenciosamente. Um upload incompatível
gera conflito com instrução atualizar aplicativo, não reinsere dados
sem consentimento nem sobrescreve alterações locais. Exclusão de backup
inteiro via mecanismo próprio exige nova proteção explícita quando há
registros native-add; não permitir bypass via DELETE/TRUNCATE ou restore
legado. Conta excluída conserva política de remoção pessoal existente.

Flutter: usar automaticCloudBackup e applyRemote já existentes com
reconciliação por revisão/digest owner, inclusive entrada/aplicativo em
foreground. Nenhum novo upload de snapshot pelo Yomi. Provar que adição
remota + edição local independente convergem sem perda, e que status
normal da Home reconta quadrinhos. Edição simultânea mesma identidade
ou restore conflitante exige revisão, não escolher título. Usuário sem
base local conserva biblioteca e segue merge explícito; dispositivo
vazio usa restoreEmptyAccount. Remoção da ficha protegida no editor
Boxd gera intenção individual e atualiza base; revogar monitor não
exclui obra nem histórico.

## Provas obrigatórias antes de habilitar

Implementar testes PG17 + PostgREST descartável no harness real
`test_writer_generation.py` aplicando os arquivos reais de migração,
sem mock que simule geração; teste unitário Deno do verificador por
respostas sintéticas, Dart MediaEntry/backup/merge e Kotlin diálogo +
wire. Matriz:

1. Adicionar resultado público sem abrir Boxd, com metadata verificada,
   inclusive título com apóstrofo curvo; confirmação gera uma ficha,
   uma autorização e um link; v60 fetch reconstrói exatamente a ordem.
2. Criar personalizada sem provedor, metadados editados, caracteres
   Unicode, sem IDs/URLs/capa dados de fontes privadas.
3. Reuso de ficha existente sem consentimento individual após clique;
   manter histórico/manual/rating/preferências; conta sem consentimento
   não recebe grant antes do commit; cancelar deixa estado intacto.
4. Homônimo chama chooser, seleção exata e outra edição explicitamente
   distinta; dois registros com mesmo provider ID não fundem nem
   criam terceiro; >5 candidatos e rate limit.
5. Revogação, troca conta/sessão, gate OFF, input malformado, URL/data/
   source extra, cache verificado ausente/expirado ou mismatch provider/
   ID/tipo: negar; dono B não lê nem infere registros do dono A.
6. Replays simultâneos exatos, timeout depois do commit, receipt usado/
   retirado e tentativa alterada: no máximo uma ficha, grant e link;
   relink explícito novo UUID, tombstone anterior, histórico preservado.
7. Corrida writer regular vs prepare/commit (mesma conta), CAS mudou:
   rollback seguro; corrida duas inclusões mesmo ID e parent ausente;
   próximo estado normal reapresenta seleção, sem escrita parcial.
8. Snapshot obsoleto e snapshot recém-fetched que omite ficha protegida,
   writer legado, restauração e DELETE parent: não apagam silenciosamente.
   Testar PATCH direto no parent, POST/upsert direto pela rota /miau_backups,
   alteração de quantidade de entradas legacy e posições/ordem v60; nenhuma
   mutação direta de parent protegido pode passar a verificação, nem alterar
   a reconstrução/ordem da biblioteca.
   Remoção explícita consume receipt exact uma vez, impede recriação de
   identidade antiga e preserva histórico permitido.
9. CloudMerge no cliente com alteração local de ficha independente,
   sincronização offline/reinício, conta trocada, editor aberto, dispositivo
   vazio e biblioteca local sem base: preserva tudo, conflitos visíveis,
   identidade nova fica na Home e no filtro Quadrinhos.
10. Catálogo read_link/confirm nativos, após commit o fence da outbox
    e importação atual funcionam sem inventar datas ou notificações,
    leitura nova entra no diário apenas uma vez.
11. Verificar grants reais, OAuth pre-request, sessão/revogação e
    compatibilidade com clients antigos no staging descartável; teste
    físico Android de instalação/atualização nos dois apps, sem app switch.
    Aprovação de SQL hospedado e publicação é etapa separada.

## Candidato de implementação, não aprovado para implantação

Arquivos `native_add_candidate.sql` e `native_add_removal_candidate.sql` são
candidatos executáveis ainda **não validados em PostgreSQL/PostgREST**.
Aplicar somente no banco descartável do harness (base fresca writer/history);
`test_native_add.py` inclui bootstrap, cache, replay, owner, parent DML direto,
CAS, remoção v61 e revogação. O guard do verificador é
`miauboxd_miauyomi_verify_catalog_v1()` (POST, autenticação e gate). O Edge
contém o verificador público, testado sinteticamente; não houve consultas
reais nem execução Deno. Flutter também não foi executado.

Remoção individual: Boxd registra intenção local owner + ID/incarnation,
não no backup. No sync após omissão explícita, chama
`miauboxd_books_prepare_native_removals_v1(p_expected_revision,p_records)`
com pares exatos, captura o epoch da linhagem ativa no recibo curto e usa-o em
`miauboxd_books_backup_upload_v61(snapshot,expected_revision,p_removal_receipt)`.
A remoção/tombstone é atômica com writer v60; restore/omissão sem intenção
conflita inclusive via endpoints diretos. O usuário que escolhe excluir
o backup inteiro usa `miauboxd_books_backup_delete_v61(p_expected_revision,p_confirm)`
quando a cópia contém registros native-add. Uploader comum conserva v60.
As proteções não dependem do gate estar ON depois da criação.

### Recriação explícita após excluir somente o backup na nuvem

Exclusão individual e exclusão da cópia inteira são ações diferentes.
`native_protection` registra `retirement_reason`:
`work_removed` nunca pode ser adotado; `backup_deleted` permite uma
nova linhagem de nuvem, **sem trocar o ID nem a incarnation local**.
A tabela append-only `miauyomi_native_retirements` registra a geração
e o motivo de cada linhagem encerrada. O arquivo local de anexos e o
histórico continuam associados ao identificador original.

O arquivo `native_add_adoption_candidate.sql` define
`miauboxd_books_prepare_native_adoption_v1(p_expected_revision,p_records,p_confirm)`
e `miauboxd_books_backup_upload_v62(snapshot,expected_revision,p_adoption_receipt,p_removal_receipt?)`.
Somente OAuth Boxd, owner/session, confirmação explícita, CAS de
ausência ou revisão atual e pares ID/incarnation exatos; o recibo
vincula os epochs de linhagem e os tombstones de geração.
A adoção só é permitida quando a geração anterior está tombstonada
e a aposentadoria anterior é de backup inteiro. Na única transação
do v62, reativar proteção com novo epoch, usar writer v60 sem editar
o snapshot local, provar que o gatilho AFTER avançou a geração e
consumir recibo. Nenhum consentimento/monitor antigo é reativado.
Uma exclusão individual já aposentada não pode voltar com o mesmo
ID, mesmo quando a pessoa apaga a cópia inteira mais tarde.
A revisão CAS vale somente dentro de uma vida da linha parent. O gatilho
AFTER DELETE, junto do mesmo lock por owner, invalida todos os recibos
não consumidos de add/remoção/adoção inclusive na exclusão legada
permitida; não invalida histórico de recibo consumido, cujo replay ainda
exige link ativo. O epoch da linhagem da remoção também é revalidado
independentemente. TRUNCATE não pode apagar um parent com proteção ou
recibos pendentes. Assim a revisão reiniciada em 1 não ressuscita intenção.
O writer/parent não aceitam IDs reservados sem uma linhagem ativa
exata da respectiva conta, incluindo importação antiga de outro dono.

O app Boxd pede a intenção de recriar na confirmação de Enviar
backup/Mesclar; ao reativar sincronização com backup ausente e
registros locais native-add, mostra confirmação específica, vincula
a intenção local ao hash do owner/client/session (sem token), e
permite primeiro backup automático uma vez. Mudança de sessão não
reutiliza essa autorização. Uma vez enviado, o marcador é removido.
O recibo do servidor é curto, não armazenado em disco, e a adoção,
quando indicada, pode ser atômica com uma remoção individual
previamente confirmada. Auto-sync sem intenção explícita não re-adota
linhagens. Restore legado que tenta inserir ID removido continua
conflito explícito, preservando biblioteca local.

O workflow existente `miauyomi-writer-generation-proof.yml` executa a prova
`native` como terceiro job da matriz (banco PG17 novo e fixture isolada,
sem workflow/run adicional), pois `install_writer()` cria papéis e gatilhos.
`test_native_add.py` agora inclui rejeição direta da flag custom-only em catálogo,
tentativa de reenvio v60 depois
de excluir backup, ABA de revisão 1→excluir→readotar em revisão 1,
recibos antigos add/remove recusados, revínculo novo explícito e
exclusão legada também invalidando intent pendente, re-adopção v62 com a mesma snapshot e mesmos
ID/incarnation, proteção do dono, lineage epoch 2, geração nova e
read_link antigo 409. Inclui também recusa de restauração do registro
individualmente removido, DML direto, ordenação do sidecar, >5
homônimos, refinamento por edição e revogação. Os testes Flutter de
intent incluem owner, incarnation, adoção explícita e undo com
nova identidade para uma remoção individual já efetuada. O undo
mantém histórico e campos da ficha, mas a integração com anexos
locais após uma exclusão individual (distinta de excluir backup)
ainda precisa de prova de uso real.

## Limites de validação

O código é um candidato de implementação, revisável mas sem execução
PG17/PostgREST ou Flutter. O verificador teve 18 testes sintéticos no
Node v24 com shim Deno, não houve Deno/typecheck real ou consulta.
A ativação geral existente do monitor não é alterada; gate native-add
novo permanece OFF. Nenhuma alteração em produção, refs, PR, CI,
APK ou release. Não liberar antes das provas descartáveis, QA local
de anexos, revisão independente e autorização de implantação.
