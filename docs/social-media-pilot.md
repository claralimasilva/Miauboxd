# Miauboxd: anexos de publicações e resenhas

O piloto foi consolidado no #172. Não é o envio de EPUB:
não compartilha rotas, objetos, pastas ou permissões do Miau Estante. Não
habilitar o piloto nem aplicar a migração em um ambiente real a partir deste
rascunho.

## Fluxo

O clipe fica junto de Postar/Salvar resenha. É possível revisar e remover o
anexo antes do envio. O primeiro piloto aceita um PNG, JPG, WebP ou GIF de até
3,5 MiB. Os bytes de arquivo enviados pelo usuário pertencem a um objeto privado
versionado com prefixo exclusivo `social-media/`. O celular e a web nunca
recebem URL do S3; o endpoint autorizado serve a versão exata, sem cache.
As consultas de existência são agrupadas por página, e o arquivo só carrega
quando a pessoa toca para vê-lo. Isso respeita também o aviso de spoiler.

A resenha é publicada pela projeção social existente, que não recebe resenhas
locais/privadas. Uma publicação privada só deixa o autor e os leitores
autorizados pela mesma regra da publicação consultarem o anexo. Alterar a
visibilidade ou apagar a obra/publicação não torna o objeto público. Se o texto
da publicação for salvo e o anexo falhar, o formulário informa e tenta enviar
ao mesmo post, sem publicar uma segunda vez. Nenhum upload ocorre ao escolher
o arquivo.

## Exibição nos cards

O anexo aparece sozinho no card quando ele está na tela ou a até 300 pixels
dela, com no máximo três leituras ao mesmo tempo. O servidor permite 120 por
minuto por conta. Os bytes ficam só na memória (16 MiB, 10 minutos) e são
descartados ao trocar de conta, de amizades ou de bloqueios; uma recusa nunca é
guardada. Conteúdo marcado como spoiler só é lido depois de revelado. O arquivo
baixado é o original reencodado, de até 3,5 MiB: não há miniaturas no servidor.

## GIPHY

O site do casamento Clara/Pedro usa GIPHY. Aqui o cliente consulta
`api.giphy.com` diretamente, sob ação explícita, em português e com classificação
PG. Uma seleção persiste apenas o identificador do GIF que a pessoa decidiu
anexar. Não são persistidas URLs, resultados de busca, chaves do site do
casamento nem cópias de GIFs do catálogo. A leitura revalida o acesso ao pai e
resolve o identificador diretamente no fornecedor. Referência:
[práticas oficiais](https://developers.giphy.com/docs/api/best-practices/).

A busca fica API-off por padrão (`MIAU_SOCIAL_GIPHY_ENABLED` falso, além de
`MIAU_SOCIAL_MEDIA_ENABLED` falso). Antes de liberar: confirmar o uso de IDs em
postagens e termos com a GIPHY, registrar chaves **públicas de cliente** próprias
por plataforma e validar o fluxo com elas. O app inclui as artes oficiais de
atribuição da GIPHY para fundos claros e escuros, e mostra o autor ou a fonte
fornecida pela API. Eventos de analytics não são enviados neste piloto. Não incluir valores de chaves em Git nem reutilizar as do casamento.

## Servidor de preview

O serviço Node 24 está em `services/social-media`. Rode `npm ci` nessa pasta.
O teste de integração usa um PostgreSQL descartável local chamado
`social_fixture` vazio com os papéis anon, authenticated e service_role.
Defina `SOCIAL_FIXTURE_DATABASE_URL` para esse banco e rode `npm test`.
O teste simula Auth e S3, usa PostgreSQL real e reencoda imagens com Sharp.
A matriz de CI também executa as migrações de Juntos em bancos separados.

No preview isolado, o esquema 64 requer as tabelas de posts e resenhas.
Use um gateway HTTPS que encaminhe somente `/functions/v1/miauboxd-social-media`
e a subrota `/presence` para o processo local `node server.mjs` na porta 8787.
Limite o corpo a 3,5 MiB e aplique limite por origem de rede antes do proxy.
O serviço verifica a identidade no Supabase Auth, limita operações por conta
e usa o papel authenticated para consultar a visibilidade de cada anexo.

- Configure SOCIAL_WEB_ORIGIN, SUPABASE_URL, SUPABASE_ANON_KEY e
  SOCIAL_DATABASE_URL somente no servidor. O papel do serviço precisa poder
  assumir authenticated, executar os RPCs do 64 e acessar os limites no
  esquema privado. Não use a conta administrativa do banco.
- Configure SOCIAL_BUCKET privado e versionado. O bucket existente do Miauboxd é permitido apenas com a configuração de pasta isolada abaixo.
  O serviço precisa verificar o versionamento, criar objetos e ler versões
  apenas em social-media/. Use outra identidade para `node server.mjs cleanup`
  com permissão de listar versões nesse prefixo, apagar versões exatas e
  atualizar e remover somente registros de limpeza e reservas vencidas.
  Agende a coleta a cada 15 minutos e monitore falhas e reservas sem versão.
- A liberação depende de MIAU_SOCIAL_MEDIA_ENABLED no app e no servidor.
  Mantenha ambas desligadas até validar o gateway, as permissões reais do
  bucket, a alteração de privacidade e a exclusão com duas contas de teste.
  O catálogo GIPHY tem controle independente no app e no servidor.
- No build isolado do app, defina `MIAU_SOCIAL_MEDIA_ORIGIN` para a origem
  HTTPS do gateway de mídia (sem caminho, porta personalizada ou parâmetros).
  Sem a configuração, o clipe fica desligado mesmo que o flag esteja ligado.
  O app não tenta a URL do Supabase Auth como fallback nem segue redirects.
  Só use um gateway controlado pelo projeto: ele recebe o token da Conta Miau.
  Os builds oficiais continuam sem esses defines até o piloto ser validado.

### Vercel Preview

O script lê `MIAU_GIPHY_WEB_CLIENT_KEY` apenas em `Preview`, com
`MIAU_SOCIAL_MEDIA_PREVIEW_ENABLED=true` e a origem HTTPS dedicada definida em
`MIAU_SOCIAL_MEDIA_ORIGIN`. Sem chave, o piloto permite apenas arquivos
locais; sem gateway, não habilite o piloto. A configuração não modifica
login, proteção da prévia nem o build de produção.

#### Prévia só de GIFs da GIPHY

Num serviço de preview conectado a um banco de teste com o esquema 64,
`SOCIAL_GIPHY_ONLY=true` permite salvar, listar e remover referências da
GIPHY sem configurar nenhum bucket ou credencial AWS. Exige
`MIAU_SOCIAL_MEDIA_ENABLED=true` e `MIAU_SOCIAL_GIPHY_ENABLED=true`; uploads
binários e leitura de bytes falham fechados. A limpeza nesse modo só toca
referências da GIPHY. Arquivos locais ficam para a prévia com S3 versionado.

## Liberação de arquivos da galeria no aplicativo oficial

O PR de liberação é separado do preview. PNG, JPEG, WebP e GIF da galeria
usam o clipe; **Buscar GIF** da GIPHY fica desligado tanto no APK quanto
na web e `MIAU_SOCIAL_GIPHY_ENABLED` deve ficar desligado no servidor público.
Não precisa de chave GIPHY.

**O PR não ativa sozinho.** Primeiro valide que o gateway HTTPS do Miauboxd
está publicado, que o esquema 64 e a limpeza funcionam, que o S3 está privado
e versionado e que duas contas fictícias passam no teste real de upload,
visibilidade, animação e exclusão da versão exata. O servidor público deve
usar `SOCIAL_GIPHY_ONLY=false` e uma identidade AWS exclusiva dos anexos.
 
Depois dos testes, configure `MIAU_LOCAL_ATTACHMENTS_ORIGIN` com a origem
HTTPS do gateway e `MIAU_LOCAL_ATTACHMENTS_ENABLED=true` em **ambos**:
variáveis do repositório Actions para o APK e variáveis **Production**
da Vercel para a web. Sem as duas variáveis válidas o clipe continua oculto.
Reproduza o piloto com o navegador e o APK oficiais antes de anunciar.
Para interromper uploads imediatamente, mantenha a flag do servidor
`MIAU_SOCIAL_MEDIA_ENABLED` desligada; desative também o flag de build
nas duas plataformas para que novos builds ocultem o clipe.

### Usar o bucket existente do Miauboxd

Não crie outro bucket. Defina `SOCIAL_BUCKET` e `ESTANTE_BUCKET` como o nome
do bucket já criado do Miauboxd, `SOCIAL_REUSE_MIAUBOXD_BUCKET=true` e
`SOCIAL_EXPECTED_BUCKET_OWNER` como o número da mesma conta AWS. Em modo
compartilhado, o serviço não inicia com conta ausente, destino incompatível,
ou versionamento desligado. Todos os comandos S3 incluem o dono esperado.

Use identidades separadas, sem reaproveitar a role da Estante. O runtime
precisa apenas de `s3:GetBucketVersioning` nesse bucket e
`s3:PutObject`/`s3:GetObjectVersion` em `social-media/*`. A identidade de
limpeza precisa de `s3:GetBucketVersioning`, `s3:ListBucketVersions`
limitado por `s3:prefix=social-media/*` e `s3:DeleteObjectVersion` somente
em `social-media/*`. Não dê aos anexos acesso aos objetos dos ebooks,
aos backups do Miauyomi ou permissão para alterar bucket ou política pública.
As chaves são sempre derivadas do UUID no próprio serviço, com esse prefixo
fixo. Sem a confirmação das permissões reais, não habilite no app público.

## Candidato serverless econômico (não implantar automaticamente)

O Vercel Hobby limita corpos a 4,5 MB; o limite abaixo de 3,5 MiB vale para
seleção, API, imagem reencodada e leitura. Mantém Sharp no gateway e não
expõe URLs de escrita/leitura S3 nem resultados não sanitizados. O upload
direto de um arquivo à área de produção, mesmo usando URL assinada, não
substitui essa validação. Uma arquitetura com quarentena seria outra frente.

Gere dois pacotes separados (fora do checkout), em Node 24:
`node services/social-media/make-vercel-bundles.mjs /tmp/media-bundles`
O compilador strip do Node converte exclusivamente os módulos TS compartilhados
para MJS sem mudar comportamento. O pacote gateway só contém rotas públicas
de mídia e presença, protegidas pelo token da Conta Miau. O pacote cleanup
declara função privada Vercel Schedules a cada 15 minutos, sem URL pública.
Se Schedules não estiver disponível no plano, não habilite o serviço público
até validar alternativa de agendamento seguro.

**Não foram criados projetos, roles ou credenciais de produção por este
candidato.** O plano de ativação, após teste integrado e confirmação explícita:

1. Confirmar disponibilidade do Vercel Schedules e limites/cotas do plano.
   Criar projetos isolados `miauboxd-media-gateway`, `miauboxd-media-cleanup`
   dentro do time <VERCEL_TEAM_SLUG>. Nenhum deles hospeda o app ou a Estante.
2. Criar roles AWS nomeadas
   `miau-social-media-gateway-production` e
   `miau-social-media-cleanup-production` na conta própria <AWS_ACCOUNT_ID>;
   trust OIDC Vercel com issuer do time, audience `https://vercel.com/<VERCEL_TEAM_SLUG>`
   e subject igual ao projeto correspondente e `environment:production`.
   Anexar respectivamente as policies geradas de upload e limpeza, nunca
   ambas a uma role. Roles de preview independentes terminam em `-preview`
   e usam somente recursos de fixture. Não conceder acesso Estante.
3. Validar schema 64 e `supabase/sql/social_attachments_runtime_roles_candidate.sql`
   no banco de teste, depois revisar migração real. Habilitar login em
   `miauboxd_media_gateway` e `miauboxd_media_cleanup` só depois de configurar
   passwords únicos diretamente no serviço; sem abrir credenciais no Git.
   Use PostgreSQL/Supabase connection string TLS `sslmode=verify-full` e
   sem conta administrativa. Em preview use banco separado.
4. Variáveis (server-only): `SOCIAL_RUNTIME_KIND=gateway|cleanup`,
   `SOCIAL_DATABASE_ENV=production|preview`, `SOCIAL_DATABASE_URL`
   individual, `SOCIAL_VERCEL_TEAM=<VERCEL_TEAM_SLUG>`, `SOCIAL_PREVIEW_ISOLATED=true` somente preview isolado,
   `AWS_REGION=us-east-2`, `SOCIAL_AWS_ROLE_ARN` correspondente,
   `SOCIAL_BUCKET` e `ESTANTE_BUCKET` iguais ao bucket Miauboxd existente,
   `SOCIAL_REUSE_MIAUBOXD_BUCKET=true`, `SOCIAL_EXPECTED_BUCKET_OWNER=<AWS_ACCOUNT_ID>`.
   Gateway também `SOCIAL_WEB_ORIGIN=https://miauboxd.vercel.app`,
   `SUPABASE_URL`, `SUPABASE_ANON_KEY`; flags
   `MIAU_SOCIAL_GIPHY_ENABLED=false`, `SOCIAL_GIPHY_ONLY=false`.
   Deixe `MIAU_SOCIAL_MEDIA_ENABLED=false` e
   `MIAU_SOCIAL_CLEANUP_ENABLED=false` até testes. Depois, habilite cleanup
   antes de aceitar qualquer upload; confirme agenda, exclusão e auth.
5. Só então ligar o gateway e os dois flags de build da galeria definidos
   acima (Android+Web). Ao interromper upload, mantenha cleanup funcionando.
   Limitar por origem/IP no firewall, vigiar S3 transfer/storage e limites
   de funções e DB. Sem criar ALB/serviço container permanente.

As funções usam cobrança por invocação/tempo/tráfego dentro das cotas do
plano; S3 cobra armazenamento, requests e saída de dados. Não é promessa
de custo zero: antes de ativar, conferir os planos e consumo atuais.
Referências oficiais:
[Functions Limits](https://vercel.com/docs/functions/limitations),
[Schedules Limits](https://vercel.com/docs/schedules/limits),
[Function targets](https://vercel.com/docs/schedules/handle-runs).

### Two-account production pilot gate
Before turning on media in the dedicated gateway set `SOCIAL_MEDIA_ACCESS_MODE=pilot` and `SOCIAL_MEDIA_PILOT_USERS=<confirmed-auth-uuid-1>,<confirmed-auth-uuid-2>` as Production-only server environment variables. The flag `MIAU_SOCIAL_MEDIA_ENABLED=true` alone is insufficient: a missing/invalid mode or malformed, duplicated or extra ID denies all requests. Only Supabase Auth's verified user ID is trusted; caller-supplied IDs or spoofed JWT claims cannot enroll anybody. All media routes (presence, GET, POST, DELETE) apply this restriction. Keep GIPHY off. Test only private fixture posts; do not publish real attachments to the open feed. Explicit `public` mode requires a separate decision and an empty/unset pilot list; cleanup is independent of the gateway flag/access mode. None of the two real account UUIDs should be committed to the repo.

For both runtimes use the shared Supabase **Session pooler** on port 5432, role usernames `miauboxd_media_gateway.<project-ref>` and `miauboxd_media_cleanup.<project-ref>`. Include exactly `?sslmode=verify-full` in each connection URL. Configure `SOCIAL_DATABASE_CA_PEM` with the official root certificate downloaded from the project Database Settings (PEM text, not the path). The runtime explicitly pins that CA, requires TLS hostname validation and rejects additional connection URL parameters. Never commit password/connection URI. Do not use transaction pooling on 6543 for the session-level advisory lock.

The gateway authenticates and checks the allowlist before opening either AWS or the database, so fake Bearer tokens and non-pilot accounts generate no S3/STS/DB work. The verified identity is scoped to that single request; the media handler reuses it without a duplicate Auth call.
