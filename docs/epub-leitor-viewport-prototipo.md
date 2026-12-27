# Leitor EPUB com um único motor (rota isolada)

Estado: **integrado em uma rota própria e desligado na versão oficial**. Só abre
em Android e em build feito com `--dart-define=MIAU_EPUB_VIEWPORT_READER=true`.
Nenhum workflow passa essa opção (um teste vigia) e não há preferência que a
ligue. O código e os arquivos do motor vão no APK, mas nada os abre.
Origem: protótipo do PR #252 e referência #249, que não foram alterados.

## A rota

- `EpubShelf.open` desvia para `openEpubViewport` só com a opção ligada, só para
  EPUB e nunca quando há pedido de posição do KOSync. Se o motor falhar, o
  leitor atual abre no lugar.
- O anexo é apenas lido. Posição e aparência ficam em duas preferências do
  aparelho (`epub_viewport_places_v1` e `epub_viewport_choices_v1`), fora do
  backup. A posição guarda só números, sob um hash de conta, livro e anexo, e
  vale para os 60 livros mais recentes. Sair da conta não apaga essas duas.
- Conta, livro e arquivo anexado são conferidos de novo antes de abrir, antes
  de cada gravação (posição e aparência) e antes de cair no leitor atual. Se
  algo mudou, o leitor fecha, nada abre no lugar e nada é gravado.
- Posição que não existe no livro, ou que cai no meio de um caractere, é
  recusada, assim como modo, página ou total impossíveis. Resposta anterior ao
  último salto ou à última mudança de aparência é ignorada.
- O marcador salvo, o progresso da ficha e o KOSync não recebem nada desta rota.

## Estilo do livro

`LocalEpub.parseForViewport` lê o mesmo texto e acrescenta o que o leitor atual
ignora: `font-size`, margens e recuo relativos (`em` e `%`), itálico do
parágrafo e entrelinha a partir de 1,0. O leitor atual recebe os valores de
sempre. As proporções do livro valem sobre a letra escolhida. As cores do livro
só aparecem em papel claro e com contraste de pelo menos 4,5.

## Por que o #249 falhou no aparelho

- A paginação media as linhas do Flutter e tentava encaixá-las em folhas. Quando
  as caixas de linha se sobrepõem (`overlappingLines`), não há corte seguro.
  Tolerância maior só troca a recusa por texto cortado.
- As fontes ficavam em outro motor, com um WebView por trecho de 2.000
  caracteres. Cada trecho novo criava documento, fontes e a capa "Carregando".

São dois motores com medidas diferentes. A correção é ter um só.

## O que os leitores maduros fazem

O [Readium](https://github.com/readium/kotlin-toolkit) pagina com colunas CSS e
vira a página rolando o WebView
([CSS](https://github.com/readium/css/blob/develop/docs/CSS03-injection_and_pagination.md)).
A posição é um `Locator` com progressão, não um número de página.

Não usamos o toolkit inteiro. Ele abre o HTML da publicação com JavaScript
ligado e expõe um objeto nativo à página (`addJavascriptInterface(webView,
"Android")`, em `R2EpubPageFragment.kt`). Isso contraria o bloqueio exigido aqui.
Também usa um WebView por capítulo, o que recarregaria as fontes a cada um.
Aproveitamos a técnica e mantivemos o nosso isolamento.

## Como funciona

- **Um documento por livro.** O WebView e o iframe `sandbox` duram o livro
  inteiro. As fontes entram uma vez, na abertura.
- **Páginas são colunas CSS** da altura da tela. O próprio navegador decide onde
  cada linha cai. Virar a página só muda a rolagem horizontal.
- **Capítulos vizinhos já montados.** Ficam no máximo três, lado a lado. Se o
  próximo atrasar, a página atual continua na tela.
- **Rolagem contínua** é o mesmo documento com outro modo de CSS. Capítulos
  curtos podem dividir a tela; aí entram os visíveis e um vizinho de cada lado.
- **Posição semântica:** capítulo, parágrafo e caractere. É o mesmo
  `EpubAnchor` já usado pelo KOSync. Só muda quando a pessoa navega, então
  mexer na letra várias vezes não desloca a leitura.
- **Fim da virada:** a página só é dada como parada quando está mesmo no lugar.
  WebView até a 113 não tem `scrollend`; com quadros lentos, esperar por tempo
  desfazia a virada (visto no Android 14).
- **Linha maior que a tela:** o leitor passa para rolagem em vez de cortar.

## Isolamento

O EPUB continua passando pelo parser atual. O navegador recebe só texto (como nó
de texto) e valores de estilo validados. O iframe tem origem opaca, CSP
`default-src 'none'` e um único script permitido por hash, fixado em `host.html`
por `seal.mjs`. O WebView atende só cinco arquivos do app. A conversa com o
nativo usa uma porta de mensagens, sem objeto Java exposto.

## Testar

O workflow `epub-viewport-prototype.yml` roda tudo em máquinas descartáveis:
Chromium e emuladores Android 14 e 16, com um app separado
(`com.clara.miauboxd.viewportqa`) e um livro sintético. Nenhum APK entra em release.
O emulador roda em modo avião: com rede, o Play Services baixa módulos, reinicia
e o Android encerra junto o app de teste.
Depois de editar `assets/epub_viewport/`, rode `node tools/epub_viewport_reader/seal.mjs`.

## APK para testar com um livro próprio

`stage.py DESTINO --arquivo` monta outro app separado, "Miau EPUB QA"
(`com.clara.miauboxd.viewportarquivo`). Ele convive com o Miauboxd instalado e
não lê nada dele.

- O livro vem do seletor do Android (`ACTION_OPEN_DOCUMENT`), que recebe o pedido
  `EXTRA_LOCAL_ONLY`; escolha um EPUB já baixado no aparelho, pois o provedor
  pode não respeitar esse pedido. O app lê até 32 MiB direto para a memória,
  seja qual for o tamanho declarado. Não há cópia nem permissão persistida:
  fechou, precisa escolher de novo. Uma seleção não pode responder pela
  seguinte; ao sair da Activity, a leitura pendente é descartada e o fechamento
  do fluxo é solicitado fora da thread da interface.
- Passa pelo mesmo `LocalEpub.parseForViewport`, com os mesmos limites de ZIP,
  fontes e CSP, e pela mesma tela.
- Sem permissão de rede, conta, banco ou KOSync. O log só tem palavras fixas
  (`aberto`, `recusado grande`), nunca nome, título ou texto do livro.
- A depuração do WebView fica desligada. O app do livro sintético continua com
  ela, porque o roteiro do emulador precisa.
- Posição não é guardada: cada abertura começa do início. A aparência dura até
  fechar o app.

O CI guarda o APK por 7 dias no artefato `miau-epub-qa-apk`, com o SHA-256, e
testa nos emuladores esse mesmo arquivo. A chave é a de depuração da máquina do
CI, diferente a cada execução: para trocar de versão, é preciso desinstalar.

As imagens de teste do Android deixam todo WebView aberto à depuração, qualquer
que seja o pedido do app. Que ela está fechada só se confirma em aparelho comum.

## Limitações

- O parser atual entrega parágrafos simples: não há imagens, tabelas nem
  itálico ou negrito em parte da frase.
- A progressão das páginas é sempre da esquerda para a direita. Texto em árabe
  aparece certo, mas o livro não abre pela direita.
- No máximo seis fontes e 3 MiB por livro, das mais usadas para as menos.
  Se uma fonte declarada pelo livro não for carregada, a tela avisa.
- Exige WebView recente (cerca de 97 ou mais). Num mais antigo o leitor avisa
  a falha em até 10 s, e quem o usa precisa mostrar outra leitura.
- Falta: leitor de tela, teclas de volume, ligação com o marcador salvo do leitor atual
  (`epub-v1` guarda trechos de 2.000 caracteres), KOSync, Web/PWA, consumo de
  bateria e teste em aparelho físico.

## Preferências de leitura do piloto isolado

A opção Texto justificado modifica somente o alinhamento dos parágrafos de
prosa; títulos, citações, versos, listas, fontes embutidas e estilos restantes
continuam como antes. A posição semântica é restaurada pela mesma relayout.
A opção Animação de virada controla viradas programáticas por toque, setas,
volume e teclado; o movimento direto do dedo continua nativo. O modo sem
animação não usa transição suave e respeita a preferência de movimento reduzido.

No APK sintético, "Virar com botões de volume" é opt-in: volume − avança,
volume + volta; na rolagem, move aproximadamente uma tela. O Activity QA
reutiliza o gate nativo existente com canal separado, somente após o leitor
estar pronto e enquanto estiver em primeiro plano sem modal. Ao fechar,
pausar, abrir aparência/capítulos ou sair da rota, o lease é revogado e os
botões voltam a controlar o som. Nada disso exige permissão ou rede.
A sessão QA lembra escolhas e marcador em memória ao reabrir o livro
sintético; a rota experimental já tem preferências locais próprias.
O dispatcher de volume novo não está registrado no Activity oficial e a opção
não é oferecida nessa rota: a integração real com arquivo e Conta Miau,
inclusive o dispatcher oficial, exige etapa separada. Não altera KOSync.

Os testes da interface e do navegador são sintéticos; confirmar no aparelho
os botões físicos, a página instantânea e a justificação com as fontes originais.
