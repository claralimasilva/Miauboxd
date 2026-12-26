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

## Enviar a posição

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


## Optional local automatic resume pilot

The local switch defaults OFF, scoped to the current KOSync settings owner,
server and account. Enabling it creates a random epoch; disabling, removing
or changing the connection invalidates previously recorded checkpoints. No
credentials, epoch or checkpoint are exported.

Only native EPUB section starts are eligible. The reader still persists
`epub-v1:<section>`, not an in-section vertical offset. It does not claim
exact rendering of an interior KOReader pointer, PDF, isolated renderer or
font-preview mode. A fresh authenticated GET and a validated structural
anchor are required. First use with no local position may automatically move;
an existing local position without a clean checkpoint, a divergent marker
at equal server timestamp, an older marker or any invalid response requires
the existing explicit prompt (or preserves position if unavailable).

After an exact native start is agreed or a manual send is read back, a clean
checkpoint can be kept only on orderly exit without intervening navigation,
vertical scroll, preview/session changes or save failure. A local atomic
lease consumes the checkpoint on open; another reader, attachment replacement,
owner switch or crash invalidates it. Reopening without local changes can
resume a newer server-accepted marker even when its percentage is lower.
The KOSync document identifier remains the existing sampled file hash, not
a cryptographic proof of identical EPUB bytes across devices; use the same EPUB.

Server timestamps are receipt time, not the time a device was actually read.
Standard KOReader sync server `update_progress` does auth then unconditional
Redis HSET, writing `os.time()`. No compare-and-swap, revision or idempotency
exists in that protocol (upstream syncs_controller.lua). Automatic exit PUT
therefore remains disabled, as in the previous safety contract. An immediate
GET compared against a baseline before a PUT, with no offline replay/retry,
would reduce stale writes but does not eliminate another writer between
GET and PUT. The safe next step is a compatible server extension with atomic
conditional revision/update and idempotency, plus tests on two isolated
devices and explicit owner opt-in. No change to stock server, no remote write
on close, and no new real endpoint in this pilot.

The owner settings writer is serialized across dialog/reader instances. A mutation invalidates pending resume decisions before secure-storage I/O, with a final synchronous guard before navigation. Stale leased writers cannot modify a newer reader's local checkpoint. This is deliberately not the normal Android font-preview/paginated reader path; that requires a persistent exact anchor shared by the real renderer and page/scroll position before safe automatic resume is possible.

The in-process opaque book generation also invalidates synchronous navigation eligibility before any competing lease claim, unleased location write, attachment replacement or removal reaches SQLite. The preview generation, active renderer and owner/consent guards are checked again after async decision and before native jump or frame reveal.
