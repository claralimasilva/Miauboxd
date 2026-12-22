# Miauboxd: anexos de publicações e resenhas

Este piloto acompanha a correção de filmes no #169. Não é o envio de EPUB:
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
por plataforma, integrar a marca oficial e validar os eventos recomendados
quando autorizados. O texto de atribuição neste rascunho não substitui a marca
oficial. Não incluir valores de chaves em Git nem reutilizar as do casamento.

## Antes do preview integrado

- Compor e testar a função com validação de JWT, leitura de presença com o token
  do visitante e permissões limitadas. CORS somente na origem aprovada.
- Implementar o decoder com limites de dimensões, tempo, frames e pixels
  decodificados; reencodar/limpar metadados preservando a animação. A
  assinatura de arquivo sozinha não valida uma mídia.
- Conectar um bucket/prefixo versionado isolado com IAM mínimo e um coletor
  que processe reservas expiradas e apague a versão exata dos tombstones.
- No preview com duas contas fictícias, testar anexo público/privado, mudança
  de visibilidade, exclusão com verificação no storage, GIF animado, erros e
  repetição de envio. Android e web, sem usar a biblioteca de Clara.
