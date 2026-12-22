# Miauboxd: anexos de publicações e resenhas

O piloto foi consolidado no #172. Não é o envio de EPUB:
não compartilha rotas, objetos, pastas ou permissões do Miau Estante. Não
habilitar o piloto nem aplicar a migração em um ambiente real a partir deste
rascunho.

## Fluxo

O clipe fica junto de Postar/Salvar resenha. É possível revisar e remover o
anexo antes do envio. O primeiro piloto aceita um PNG, JPG, WebP ou GIF de até
5 MiB. Os bytes de arquivo enviados pelo usuário pertencem a um objeto privado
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
Limite o corpo a 5 MiB e aplique limite por origem de rede antes do proxy.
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
