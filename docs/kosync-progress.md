# KOSync: consulta e posição de leitura

Nos detalhes de um livro com EPUB anexado, **Buscar progresso no KOSync**
consulta o servidor configurado nos Ajustes. Use em ambos os leitores a
mesma cópia do EPUB e a identificação pelo conteúdo, não pelo nome.
No Readest use o KOSync compatível com KOReader, não seu serviço de
biblioteca, arquivos ou anotações.

A consulta leva apenas o identificador padrão do KOSync e a autenticação
local. Não envia o arquivo, nome, título ou posição, não roda em segundo
plano, e não altera a ficha, o marcador local ou o servidor. Mesmo título
e ISBN não garantem o mesmo arquivo. O identificador amostrado do
protocolo é para interoperabilidade, não prova de identidade criptográfica.

## Próxima etapa: posição exata

O marcador atual epub-v1 registra uma página do texto reorganizado, não
uma âncora estável da edição. Guardar separadamente uma âncora local
versionada (ocorrência de spine/href original, caminho do nó de texto e
offset Unicode) e manter sua proveniência durante a sanitização e a
paginação. Preservar marcadores antigos e nunca adivinhar uma posição
quando faltar proveniência. Antes de enviar ou aplicar uma posição,
verificar a conversão exata nos dois sentidos com fixtures sintéticos no
KOReader e no Readest, inclusive espaços, comentários, elementos inline,
Unicode suplementar e itens repetidos no spine. Sem conversão exata, não
navegar e não enviar.

O servidor atribui o horário quando recebe a escrita, sem operação
condicional de comparação e substituição. Uma eventual escrita futura
deve comparar uma leitura recente do servidor, parar em conflito
ambíguo e não reenviar leituras antigas offline. Uma posição maior não
significa leitura mais recente.

Fontes de interoperabilidade, sem importar o código:
- [KOReader: cliente e posição EPUB](https://github.com/koreader/koreader/blob/master/plugins/kosync.koplugin/main.lua)
- [KOReader: identificação por conteúdo](https://github.com/koreader/koreader/blob/master/frontend/util.lua#L1017-L1042)
- [Servidor: leitura e escrita de progresso](https://github.com/koreader/koreader-sync-server/blob/master/app/controllers/1/syncs_controller.lua)
- [Readest: documentação](https://readest.com/docs/sync#koreader), [conversão CFI/XPointer](https://github.com/readest/readest/blob/main/apps/readest-app/src/utils/xcfi.ts) e [oracle de testes](https://github.com/readest/readest/tree/main/apps/readest.koplugin/scripts)
