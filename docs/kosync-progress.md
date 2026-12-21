# Retomar um EPUB do KOReader no Miauboxd

Use a mesma cópia do EPUB, servidor HTTPS e conta KOSync nos dois aparelhos.
No KOReader, identifique os livros pelo conteúdo e envie a posição. O Miau
Estante usa a mesma sincronização nativa. No celular, anexe o EPUB à ficha
e configure o KOSync nos Ajustes.

Com a conexão salva, o leitor consulta o marcador uma vez ao abrir o EPUB.
Também dá para tocar em **Buscar progresso no KOSync** na ficha. Quando o
marcador aponta para outro trecho, confira o percentual e o trecho de destino.
**Ficar aqui** e dispensar a pergunta preservam o marcador. **Ir para a posição**
abre o texto correspondente, inclusive se ele estiver antes da posição local.
A navegação salva o trecho local (epub-v1) como no índice. Ela não conclui
o livro nem publica uma atividade. Ao reabrir, o marcador local guarda o
trecho, sem guardar a rolagem interna.

## Compatibilidade

O leitor mapeia o DocFragment para a ocorrência do capítulo na ordem do EPUB,
percorre elementos e o nó de texto no XHTML original e acompanha a criação
do parágrafo durante a limpeza. A paginação local identifica o trecho que
contém o caractere. Estilos, espaços normalizados e diferenças de interpretação
do HTML podem deslocar a linha visível. Caminhos sem nó de texto,
incompatíveis ou removidos pela limpeza não geram saltos por estimativa.
Nesses casos o percentual continua disponível. A consulta automática não
bloqueia a leitura offline. Ela ignora resultados tardios se a pessoa já
trocou de trecho, conta ou anexo.

O celular faz apenas leitura do servidor KOSync com o identificador por
conteúdo e a autenticação local. Não envia livros, anotações ou posições.
O identificador amostrado serve para interoperabilidade, não comprova a
igualdade integral dos arquivos. O fluxo não atende a PDF ou HTML avulso.
