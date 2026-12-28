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
trecho não é enviada. O envio automático ao fechar permanece desativado.
Mesmo uma consulta antes do PUT não impede que outro aparelho atualize o marcador entre as
requisições. Para habilitar o envio automático com segurança, o servidor
precisa oferecer uma atualização condicional e atômica do marcador. Até lá,
a leitura salva localmente ao sair e o envio exige confirmação explícita.
Não há repetição silenciosa em caso de falha. Se o resultado não for
confirmado, consulte o marcador antes de tentar novamente.

O celular envia apenas o identificador por conteúdo, a posição e o
percentual, com a autenticação local e um identificador aleatório de
instalação por conta. Não envia livro, título, anotações ou metadados.
O identificador amostrado serve para interoperabilidade, não comprova a
igualdade integral dos arquivos. O fluxo não atende a PDF ou HTML avulso.


## Novo leitor EPUB Android: sincronização automática opcional

Nos ajustes da conexão KOSync, **Sincronizar leitura automaticamente** está
desativado por padrão. Ao ativar, o novo leitor EPUB no Android consulta o
marcador autenticado uma vez ao abrir. Um marcador estrutural inequívoco
pode ser retomado sem perguntar, inclusive atrás da porcentagem local, se
não houver uma posição local ou se a posição local corresponder ao último
checkpoint confirmado. Uma posição local exatamente igual também é válida.
Um marcador mais antigo, empate de timestamps com conteúdo divergente,
identidade incompatível, alterações locais não confirmadas ou ausência de
rede preservam a posição local. A interface informa conflito em uma mensagem
breve e não usa porcentagem como posição exata.

A posição continua salva no aparelho em âncora de parágrafo/rune e marcador
legado com revisão local. O checkpoint de sincronização é local, vinculado
ao anexo e à autorização da conexão; não é exportado. É consumido ao abrir,
evitando retomar automaticamente diante de uma sessão interrompida.
Ao fechar depois de uma navegação estabilizada e salva, o leitor compara
uma consulta nova ao marcador recebido na abertura. Se mudou, não envia.
Se não mudou, pode fazer **um** PUT exato; confirma o resultado por GET,
inclusive após uma resposta incerta. Não envia durante viradas de página,
não repete um PUT automaticamente e não acumula fila offline. Apenas abrir,
alterar aparência ou fechar sem navegar não envia.

O servidor KOSync padrão registra a hora de recebimento, não o momento em
que um aparelho leu offline. O PUT é incondicional: outra gravação pode
acontecer entre a consulta e o envio, e segundos iguais não ordenam duas
gravações. O recurso é uma sincronização sequencial online de melhor esforço,
não uma garantia de concorrência atômica. Use a mesma cópia do EPUB nos
dois aparelhos. Os fluxos manuais do leitor anterior não mudam.
