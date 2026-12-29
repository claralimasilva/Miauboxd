# Retomar um EPUB do KOReader no Miauboxd

Use a mesma cópia do EPUB, servidor HTTPS e conta KOSync nos dois aparelhos.
No KOReader, identifique os livros pelo conteúdo e envie a posição. O Miau
Estante usa a mesma sincronização nativa. No celular, anexe o EPUB à ficha
e configure o KOSync nos Ajustes.

Com a conexão salva, o leitor consulta o marcador uma vez ao abrir o EPUB.
Também dá para tocar em **Buscar posição no KOSync** no menu **A** durante a
leitura, ou em **Buscar progresso no KOSync** na ficha. Cada consulta manual
confere o marcador atual, sem reaproveitar o resultado da abertura. Quando o
marcador aponta para outro trecho, confira o percentual e o trecho de destino.
**Ficar aqui** e dispensar a pergunta preservam o marcador. **Ir para a posição**
abre o texto correspondente, inclusive se ele estiver antes da posição local.
A navegação salva o trecho local (epub-v1) como no índice. Ela não conclui
o livro nem publica uma atividade. Ao reabrir, o marcador local guarda o
trecho, sem guardar a rolagem interna.

As instruções acima são do **Leitor anterior (KOSync)**.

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

## Enviar a posição no leitor anterior

No menu **A (Aparência da leitura)**, toque em **Enviar posição ao KOSync**.
Confira o início do trecho atual e a posição no servidor, depois confirme.
O envio substitui o marcador remoto, inclusive quando ele estiver mais adiante.
Se a posição remota mudar durante a confirmação, o app pede nova conferência.
O servidor KOSync não oferece comparação e troca atômica; evite enviar de
dois aparelhos ao mesmo tempo.

Quando o ponteiro estrutural não puder ser validado, o app oferece apenas
o percentual aproximado, com confirmação separada. A rolagem dentro do
trecho não é enviada. No leitor anterior, a saída salva a posição no
aparelho e o envio exige confirmação explícita. Uma consulta antes do PUT
ainda permite que outro aparelho atualize o marcador entre as requisições.
Não há repetição silenciosa em caso de falha. Se o resultado não for
confirmado, consulte o marcador antes de tentar novamente.

O celular envia apenas o identificador por conteúdo, a posição e o
percentual, com a autenticação local e um identificador aleatório de
instalação por conta. Não envia livro, título, anotações ou metadados.
O identificador amostrado serve para interoperabilidade, não comprova a
igualdade integral dos arquivos. O fluxo não atende a PDF ou HTML avulso.

## Novo leitor EPUB Android: sincronização automática opcional

Nos ajustes da conexão KOSync, **Retomar leitura pelo KOSync** está
desativado por padrão. Ao ativar, o novo leitor EPUB no Android consulta o
marcador autenticado uma vez ao abrir. Um marcador estrutural inequívoco
pode ser retomado sem perguntar, inclusive atrás da porcentagem local, se
não houver uma posição local ou se a posição local corresponder ao último
checkpoint confirmado. Uma posição local exatamente igual também é válida.
Um marcador mais antigo, empate de timestamps com conteúdo divergente,
identidade incompatível, alterações locais não confirmadas ou ausência de
rede preservam a posição local. A interface informa conflito em uma mensagem
breve e não usa porcentagem como posição exata.

O marcador local exato usa capítulo, parágrafo e rune (epub-v2). O
leitor anterior continua lendo seu marcador por trecho (epub-v1). Antes de
salvar a retomada do KOSync, o leitor confirma que a posição do texto está
visível no EPUB aberto. O checkpoint fica vinculado à revisão local do
anexo e à autorização da conexão. Ele é consumido ao abrir, de modo que
uma sessão interrompida preserva a posição local na próxima abertura.

Nos ajustes do KOSync, ative **Enviar posição ao fechar** junto com a
retomada automática. Ao voltar à ficha depois de mudar de trecho, o app
confirma o trecho visível e salva primeiro no aparelho. Se a posição remota
continuar igual à da abertura, faz um único envio e confere o resultado.
Em caso de divergência, posição ambígua ou falha, a posição do aparelho
é preservada. A troca de fonte ou de margem, por si só, não gera envio.

O KOSync padrão aceita gravações incondicionais. Dois aparelhos ainda podem
gravar entre a consulta e o envio. Evite fechar leituras simultâneas do
mesmo EPUB. O envio manual segue disponível no leitor anterior. O app
não enfileira envios offline.
