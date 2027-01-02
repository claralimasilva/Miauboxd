## Batch 59 — correção da integração de HQs

- Ao retornar do Miauyomi para outra ficha, o leitor de quadrinhos registrado encerra pela rota correta e termina de gravar o marcador antes de trocar de obra. Rotas não relacionadas não são fechadas automaticamente.
- Quadrinhos em Quero ler ficam somente na Lista; quadrinhos em leitura continuam no Início.
- O monitoramento reconhece quadrinhos com classificação explícita de catálogo mesmo sem campo de formato canônico, preservando a identidade e os anexos existentes. A autorização individual continua necessária. Migração de servidor candidata, sujeita a testes e implantação coordenada.

# Próxima versão

- Em Ajustes, Cole do Miau Viagens para conferir um livro, filme, série ou anime e escolher a obra sem duplicar a biblioteca ou salvar automaticamente.

- No leitor de quadrinhos, a pinça amplia ou reduz a página sem acionar a troca de página ou a rolagem.
- Quadrinhos em **Quero ler** também não aparecem no Início quando fixados (sem remover a preferência de fixação).
- Ao voltar do Miauyomi, a verificação de revisão pendente da Conta Miau é reaproveitada e a gaveta Capítulos consulta novamente o vínculo e o progresso ao retornar.

- O **Início** separa Quadrinhos dos livros e mostra também os quadrinhos recém-adicionados em Quero ler.
- Quando a sincronização automática da Conta Miau está ativa, uma obra salva pode ser enviada sem fechar a ficha. Se houver mudanças recebidas de outro dispositivo, elas aguardam o fechamento da ficha.
- Na ficha de Quadrinhos, a integração com o Miauyomi permite autorizar ou revogar o monitoramento por obra e acompanhar a gaveta **Capítulos** com lidos, pendentes e progresso, quando disponível no servidor. A sincronização preserva o histórico e não altera o progresso manual.
- Na ficha de **Quadrinhos**, importe um ZIP ou CBZ por capítulo e reabra a leitura no mesmo dispositivo. O leitor salva a posição e oferece leitura por página ou rolagem vertical, com zoom.
- O novo leitor EPUB Android permite ativar o envio da posição ao fechar pelo KOSync. Se o servidor já mostrar outra posição, o app mantém a leitura salva no aparelho.
- No novo leitor EPUB Android, a retomada opcional pelo KOSync abre a posição exata quando confirmada e conserva a posição do aparelho em caso de divergência.
- A aba **Meu perfil** agora também reúne copiar e compartilhar junto ao nome de usuário e o menu com atualizar e excluir perfil online (com confirmação em vermelho), mantendo editar e privacidade como antes.
- O catálogo e a revisão de capas separam autor, edição e origem. Ignorar ficou ao lado das demais opções de capa, com espaço para texto ampliado.
- O perfil reúne copiar e compartilhar junto ao nome de usuário. Ao aceitar uma solicitação, você pode seguir de volta direto nas notificações.
- A limpeza de cache mostra o andamento e permite tentar de novo se falhar. O leitor EPUB destaca a página atual nos controles.

- No Android, o botão **Procurar no Miauyomi** encaminha a busca para a tarefa Android do próprio Miauyomi, sem limpar a tela de leitura já aberta nem alterar vínculos ou progresso.

- O formato interno de marcadores EPUB passa a aceitar capítulo, parágrafo e posição exata no texto. Marcadores anteriores por página continuam legíveis.

- Na ficha de **Quadrinhos** no Android, o botão Procurar no Miauyomi pede confirmação antes de enviar um título ou ID público para a busca local no Miauyomi oficial. Não altera vínculos nem progresso.

- Uma obra recriada ganha uma nova identidade no backup, mesmo quando tem a mesma ficha. Uma cópia antiga sem essa identidade não comprova um vínculo anterior do Miauyomi.

- A busca de **Quadrinhos** no Descobrir reconhece os títulos nativos e as variantes dos catálogos. A ficha continua mostrando o título principal.

- Em **Buscar capas de livros**, as falhas temporárias agora informam qual fonte falhou e a causa comprovada — limite de consultas (429), tempo esgotado, resposta indisponível (5xx) ou indisponível — mantendo as sugestões já obtidas e os dados salvos em cache sem consultas extras.

- Em **Descobrir**, ao escolher uma categoria de obra, os resultados aparecem em uma grade vertical e Carregar mais acrescenta novas linhas embaixo. Na visão Todos, as prateleiras continuam compactas no celular e deslizam até as novidades ao carregar mais. Mangás, manhwas e manhuas consultam o país de origem no AniList com paginação própria; ao navegar em Quadrinhos, Carregar mais acompanha a disponibilidade da fonte, sem parar na quinta página. O texto de créditos fica separado das capas.

- Em **Buscar**, os filtros de gênero e ano seguem a categoria, o novo filtro Status permite localizar obras pelo andamento e Duração máxima aparece só para filmes, séries e animes. Os cards têm capas e ações alinhadas e uma legenda explica Favoritar e Fixar no Início.

- Em **Revisar capa**, os quatro botões ficam alinhados ao centro, um por linha, com a mesma largura e borda também em Ignorar sugestão.

- Em Início, Filmes e Livros podem ser ordenados pela inclusão na biblioteca. Toque novamente em **Ordem de inclusão** para inverter. O menu Livros também usa os nomes de atividade de leitura.

- Em Descobrir, a seção de quadrinhos populares usa o catálogo próprio do AniList. Assuntos de um registro de livro que podem se referir a outra edição não bastam para colocá-lo nessa seção; outros quadrinhos continuam disponíveis na pesquisa.

- No menu A do leitor EPUB, **Buscar posição no KOSync** consulta o marcador atual e permite escolher se deseja retomá-lo. O envio continua manual para não substituir a posição de outro aparelho sem confirmação.

- Em **Descobrir**, jogos identificados na sua biblioteca abrem a ficha da Steam ou do PlayStation. Se houver mais de uma ficha confirmada, você escolhe qual abrir. Cada plataforma mantém suas horas, conquistas e histórico.

- Em **Lista**, **Quadrinhos** separa mangás, manhwas, manhuas, webtoons e HQs dos livros textuais (inclusive nos favoritos), com filtro por subtipo e mantendo ordenação, filtros, progresso e identificadores das obras.

- O leitor EPUB aplica as fontes originais compatíveis aos títulos e ao corpo do texto. Com **Estilo do livro** ligado, a opção **Fonte original do EPUB** vem ativada e pode ser desligada no menu **A**.

- Em **Descobrir**, **Quadrinhos** reúne mangás, manhwas, manhuas, webtoons e HQs identificados pelos catálogos. Use o seletor de subtipo para filtrar os resultados. Livros continua reunindo obras textuais, incluindo light novels.

- No leitor EPUB, abra o menu A e escolha **Enviar posição ao KOSync** para sincronizar o início do trecho atual após conferir e confirmar a posição remota. A sincronização não é automática.

- No Android, o controle **Prévia de fontes do EPUB (teste)** passou da ficha para o menu **A (Aparência da leitura)** do leitor, sem alterar suas preferências nem perder a posição atual, e as fontes incorporadas de títulos e corpo agora funcionam também com tema, tamanho de texto, espaçamento e margens personalizados.

- No Android, livros EPUB têm a opção **Prévia de fontes do EPUB (teste)** para abrir a leitura com as fontes incorporadas dos títulos e do corpo do texto. A leitura normal continua disponível; a prévia usa o leitor anterior quando não consegue renderizar as fontes com segurança.

- A busca de capas de livros mostra os motivos das consultas pendentes: tempo esgotado, limite de consultas (429), resposta indisponível (5xx) ou fonte indisponível sem causa identificada. Uma consulta pode ter mais de um motivo; a ausência de correspondência continua separada, sem novas chamadas.

- Na ficha de novelas, a lista de capítulos mostra uma prévia da sinopse disponível no TMDB ou TVmaze. Toque no capítulo para ler o texto completo. A proteção contra spoilers também vale para essas prévias.

- As edições do Project Gutenberg agora exibem suas capas oficiais quando disponíveis, usando o cache de capas e mantendo o ícone de livro quando uma edição não tem imagem, sem consultas extras a cada página. Na ficha da obra, o botão **Ver edição no Project Gutenberg** abre um aviso curto explicando como abrir a página oficial, baixar o EPUB e importá-lo no leitor do Miauboxd.

- Ao marcar um livro como lido ou abandonado, ou excluir sua ficha, você pode escolher manter ou remover somente o EPUB local. O aviso informa o tamanho do arquivo e, ao remover só o arquivo, preserva o histórico e o progresso geral.

- No leitor EPUB, as fontes usadas no início do trecho ganham prioridade sobre declarações de outras páginas. O orçamento de fontes comuns sobe para 4 MiB (até seis), mantendo os limites individuais e as permissões de incorporação.

- Na busca manual de capa e sinopse de livros, os filtros de autor e ano agora começam desligados mantendo os valores conhecidos visíveis e editáveis, com busca explícita ao tocar em Pesquisar e campo de ano legível no celular.
- Em **Descobrir > Livros > Nas minhas assinaturas**, agora é possível explorar o catálogo local do Project Gutenberg sem precisar digitar um título, com paginação local, filtro por título, autor ou idioma, aviso de direitos preservado e tela dedicada quando o CSV ainda não foi instalado (sem consultas à rede por página).
- A integração de catálogo com MyAnimeList foi migrada do Jikan público encerrado para a API pública **Tenrai** (`/v1`), preservando os identificadores MAL, o cache, os limites de consulta e o fallback com AniList e Kitsu, sem usar dados da Tenrai no modelo local de recomendações.
- A busca de leitura em **Descobrir** e na revisão de capa/sinopse agora inclui mangás, manhwas, manhuas, webtoons e light novels quando os catálogos de livros não retornam correspondência útil, via **AniList**, **Tenrai / MyAnimeList** e fallback **Kitsu**, com identificadores separados dos de anime, deduplicação por relação verificada, distinção explícita de webtoon e preservação dos dados da edição e progresso de leitura.
- Nas Premiações da comunidade, a edição pode abrir um suplemento separado de Melhor Livro e Pior Livro (exigindo ao menos dois livros aprovados em cada categoria) sem alterar indicados nem votos das demais categorias; na moderação administrativa, mesmo com a cédula publicada, é possível rejeitar/arquivar indicações e vincular aliases a obras já aprovadas com segurança.
- O app está preparado para usar miniaturas proporcionais leves nos anexos de publicações e resenhas. A miniatura do GIF fica estática com selo **GIF**, e a animação aparece ao ampliar. A migração e o serviço de miniaturas precisam ser implantados separadamente; os anexos continuam disponíveis pelo serviço anterior.
- Ao ampliar uma capa nos detalhes da obra, o app passa a buscar automaticamente a versão em maior resolução nos catálogos compatíveis mantendo a miniatura já em cache como transição instantânea, com limites econômicos separados de cache em disco e opção de limpar cache de capas nos Ajustes.
- A busca em lote de capas de livros agora salva o progresso por conta a cada lote de cinco obras, diferenciando capas atualizadas, para revisar, sem reconhecimento, falhas temporárias e obras ainda não consultadas. Pausar, fechar ou reabrir o app retoma de onde parou sem reconsultar capas já resolvidas, e falhas generalizadas pausam a busca respeitando o intervalo antes de tentar novamente.
- A renovação de sessão da Conta Miau agora evita conflitos entre abas abertas e se recupera de falhas temporárias após trocar o token, preservando o acesso ao backup e ao Juntos sem misturar contas diferentes.
- Ao voltar para o app ou deixá-lo aberto sem mudanças locais, a sincronização automática consulta primeiro apenas a revisão da nuvem em ritmo mais leve, economizando bateria e chamadas de rede; no modo de alto contraste, os cartões ganharam contorno nítido em todas as paletas.
- O Diário agora acompanha todos os status da biblioteca (Histórico, Em progresso, Concluído, Quero começar, Pausado, Abandonado, Favoritos e Não é um jogo), com rótulos adaptados à categoria filtrada e listando também obras sem registros de histórico. O seletor de menu ficou alinhado à largura do botão, com cantos recortados, destaque no padrão Miau e animação suave.
- Ao publicar uma resenha, o app exibe um aviso de confirmação e volta automaticamente para o card da obra; se ocorrer erro, a janela permanece aberta com o rascunho preservado e sem envio duplicado.
- No catálogo pessoal de livros, o formulário oferece o atalho para montar o link parametrizado `/search?q={titulo}` com prévia de acentos e espaços codificados, deixando claro que o link apenas abre a pesquisa sem confirmar disponibilidade.
- Obras sem IMDb ID válido não disparam consultas à OMDb, e respostas de IMDb ID inexistente na OMDb deixam de contar como indisponibilidade do provedor.
- Séries e animes já concluídos continuam acompanhando novas temporadas com data oficial confirmada na agenda e nos avisos, sem mudar seu status nem reabrir o histórico. Para animes com cadastro separado por temporada (como Jujutsu Kaisen), o app acompanha apenas sequências oficiais da série, ignorando filmes, spin-offs e remakes, com deduplicação e respeito ao silenciamento.
- Nas Premiações da comunidade, a grade agora acomoda Melhor Livro e Pior Livro com equilíbrio em celulares e no computador assim que a edição habilitar livros, reconhecendo também identificadores alternativos de livros (ISBN, Open Library, Google Books e Apple Books) nas indicações.
- Em Premiações, contas administradoras autorizadas pelo servidor ganharam a gaveta Indicações pendentes para conferir capa, obra, categoria, contagem agregada e duplicatas, com ações para aprovar, vincular aliases à mesma obra ou rejeitar antes da abertura da votação. Usuários comuns não veem a área administrativa nem propostas privadas.
- Na busca manual de capa e sinopse de livros, agora dá para filtrar por autor e ano (ambos opcionais). As sugestões mostram título, autoria, ano da obra, ano da edição quando for diferente, editora e capa, priorizando o ano informado sem esconder opções sem data.
- A busca de livros no Descobrir e na edição de capa agora usa a mesma normalização e consulta o catálogo brasileiro BAU quando faltam edições exatas em português, mantendo os resultados alinhados sem repetir chamadas.
- No Android, a busca em lote de capas mostra uma notificação discreta de progresso com a contagem de livros verificados, atualizada em ritmo moderado mesmo ao sair do app; ao terminar, ela fecha e exibe o resultado agregado, abrindo a lista ao tocar.
- Em Revisar capa, as miniaturas ficaram maiores e cada sugestão traz o botão Aceitar sugestão (tocar na capa continua funcionando). O X do topo fecha a revisão sem ignorar a obra, e Ignorar sugestão aparece em um botão separado.
- A lista Capas sem reconhecimento ganhou o botão Buscar novamente para repetir a busca em lotes de cinco sem alterar capas já salvas nem sugestões ignoradas.
- Os avisos de capas na central de notificações ficaram compactos, entram na ordem cronológica e podem ser dispensados sem apagar as listas, que continuam acessíveis nos Ajustes. Textos e ícones da central agora alinham na mesma coluna.
- Na busca de capa e sinopse de um livro, edições da mesma obra podem ser escolhidas sem o falso aviso de que já estão na biblioteca, e livros homônimos de outra autoria aparecem marcados como obra diferente.
- No Android, quando o sistema troca o código de notificações com o app fechado, o Miauboxd tenta registrar o novo sozinho, para os avisos continuarem chegando. Se não der, ele registra na próxima abertura.
- Editar a mesma obra em dois aparelhos com a Conta Miau agora junta as mudanças sozinho, como a nota dada no Android e o favorito marcado na Web. O app só pergunta quando os dois lados mudam a mesma informação.
- Se você usa a Conta Miau também em um aparelho com o app desatualizado, seus artistas favoritos e obras ocultas não são mais apagados deste. Atualize todos os aparelhos para que cada um fique protegido.
- Buscas de livros e obras de autores já consultadas abrem do próprio aparelho, sem baixar tudo de novo a cada vez. O app também guarda mais fichas de obras visitadas e descarta primeiro as que você não abre há mais tempo.
- A sincronização automática gasta menos processamento: com o app aberto, a biblioteca só é analisada de novo quando algo muda.
- Quando um catálogo informa que não tem uma obra, as buscas das outras obras continuam funcionando.
- Na versão Web, as atualizações baixam só o que mudou, e o botão **Atualizar agora** troca de versão sem fechar as abas. Quem já usa a versão Web verá o botão a partir da atualização seguinte a esta.
- O app ficou menor: estrelas, reações, ícone e logo ocupam menos espaço e menos memória.
- Imagens e GIFs anexados aparecem direto nas publicações, nas resenhas e ao abrir uma resenha no feed de amigos. Toque para ampliar. Só carregam os que estão perto da tela, e voltar a eles não baixa tudo de novo.
- Tocar na sua resenha abre o texto para leitura, sem teclado. Use o lápis para editar ou o **X** para excluir; as estrelas continuam. O editor só abre direto quando você ainda não escreveu uma resenha.
- Em **Descobrir**, o novo ícone **Comunidade** mostra resenhas, publicações e notas de perfis públicos, com filtro por tipo de obra. Perfis privados não aparecem, e o texto só abre depois do aviso de spoiler.
- A busca de capas e edições brasileiras espera o catálogo BAU terminar de procurar, em vez de desistir na primeira resposta. Livros que apareciam sem capa podem encontrar uma agora.
- Ao avaliar um episódio, a janela de nota e a de resenha dizem qual é o episódio. No feed dos amigos e na Comunidade, a avaliação de um episódio não parece mais ser da obra inteira.
- Tocar na atividade de um episódio, em Atividades e na Comunidade, abre aquele episódio quando a obra está na sua biblioteca.
- Em Atividades dos amigos, o cartão não repete mais o nome da obra e ficou mais baixo. O botão de denunciar aparece também nas avaliações, no canto do cabeçalho.
- Os botões Aceitar e Recusar ficaram iguais em todo o app, com área de toque confortável e espaçamento uniforme entre ações, inclusive em telas estreitas e com fonte ampliada.
- A Comunidade pode mostrar quando alguém começou ou concluiu séries, animes e jogos, assistiu a um filme ou leu um livro. Só aparece quem ativar em Privacidade do perfil; começa desligado.
- No Juntos, dá para enviar de novo o convite a quem ainda não entrou no grupo.
- A janela de nota do episódio mostra também a temporada quando o catálogo a informa.
- Botões com espaçamento uniforme em coleções, comunidade, conversas, busca e catálogo pessoal. A ordenação da busca cabe em telas estreitas com texto ampliado.
- Sinopses de livros vindas dos catálogos exibem caracteres e parágrafos corretamente, sem códigos HTML visíveis.
- Em Revisar capa, busque capa e sinopse sem sair da lista; sugestões da busca em lote mantêm a sinopse encontrada.
- Na edição de capas, cole imagens ou arraste arquivos no navegador; selecione imagens JPG, PNG, WebP e AVIF quando o dispositivo conseguir decodificá-las.
- Buscar capas de livros verifica automaticamente lotes de cinco, sem trocar capas existentes. Em **Notificações**, dois cartões agrupam as capas atualizadas e os livros que precisam de revisão; confira sugestões ou procure manualmente.
- No computador, os detalhes de obras voltam ao diálogo central, com as informações secundárias visíveis. No celular, o novo visual continua e os ícones da barra de notificações têm contraste com o tema.
- A Conta Miau sincroniza a biblioteca ao abrir, voltar ao app e logo após salvar alterações. Com a biblioteca vinculada e um backup confirmado, a sincronização começa ativa, respeitando a opção de desligar.
- Enquanto o app está aberto, verifica apenas a revisão da biblioteca a cada 30 segundos e busca o conteúdo se houver alterações. Você também pode usar **Sincronizar agora** em Ajustes → Conta Miau. Alterações independentes são mescladas com uma base comum; conflitos de fato continuam exigindo escolha, sem sobrescrever os dados locais.
- O filtro **Nas minhas assinaturas** inclui livros disponíveis no catálogo Gutenberg instalado. A Conta Miau também salva o endereço do catálogo pessoal sem credenciais, respeitando a remoção ou conflitos de configuração.
- O Internet Archive não mostra um endereço fixo na ficha de livros. A consulta de disponibilidade só acontece ao tocar em **Verificar no Internet Archive** e confirma título e autoria. EPUBs de acesso aberto exigem confirmação antes de baixar.
- Fichas de obras mais limpas: Juntos tem uma ação espaçada, sinopse é somente leitura, dados editáveis ficam em Mais detalhes e estrelas/resenha em Minha avaliação. Compartilhar reúne link e card; leitura escolhe porcentagem ou páginas.
- Depois de carregar o Gutenberg, a barra de edições e os controles aparecem em **Ajustes do Descobrir → Livros**.

- Em **Notificações → Juntos**, convide amigos para acompanhar uma obra e compartilhe seu progresso só quando quiser. Nas fichas, os dados secundários ficam em **Mais detalhes**.
- Filmes em **Quero assistir** aparecem primeiro na seção Filmes do Início. Ao marcar **Assisti** na ficha, o filme entra no histórico do Diário sem precisar passar por **Assistindo**.
- No grupo da obra, se quiser, ative a atualização automática do seu progresso neste aparelho. Aceitar um convite não ativa o compartilhamento.

# Melhorias nos livros

- No EPUB e HTML, toque nas laterais para mudar de trecho e no meio para mostrar os controles com uma transição curta. Para selecionar e copiar, segure o dedo sobre o texto. Ao mudar de trecho, o leitor recalcula o limite da página sem reaproveitar o corte anterior.
- Em **Aparência da leitura**, o tema **Preto AMOLED** usa fundo preto e texto claro. O leitor aceita mais fontes locais de títulos de capítulo sem trocar a fonte do corpo, e mantém a opção de escolher outra fonte.
- No leitor de EPUB e HTML, a margem lateral pode ficar menor e a inferior reserva espaço enquanto você lê. Parágrafos ganham uma separação discreta e, ao parar de rolar, o leitor evita mostrar uma linha de texto pela metade.
- No Android, o foco esconde as barras do sistema. Revele-as temporariamente com um gesto do Android ou mostre os controles do leitor para restaurá-las.
- Mais EPUBs podem usar a fonte local do livro, incluindo alguns arquivos com folhas de estilo e fontes declaradas no formato antigo. Ainda é possível escolher outra fonte em Aparência da leitura.
- Os botões físicos de volume no Android usam o controle de páginas em EPUB, HTML e PDF quando a opção está ativa. Fora do leitor, os botões continuam controlando o som.
- EPUB e HTML abrem sem barras. Toque no meio para mostrar os controles e nas laterais para mudar de trecho. Em **Aparência da leitura**, ajuste as margens ou desligue os toques laterais.
- Quando uma fonte compatível já vem dentro do EPUB, escolha **Padrão do livro** para usá-la ou selecione outra fonte.
- No leitor de EPUB, o título do capítulo não se repete no início, e o recuo fica só na primeira linha. Se o texto justificado tiver espaços grandes, ajuste isso em **Aparência da leitura**.
- No Android, ative **Botões de volume** na barra do leitor para virar páginas em EPUB, HTML e PDF. A opção começa desligada e não muda o volume fora da leitura.
- Inclua edições do Project Gutenberg na busca baixando uma cópia local do catálogo oficial em CSV. Abra a edição escolhida no navegador e anexe o EPUB baixado nos detalhes do livro; ele fica só neste aparelho.
- No Android, anexe um EPUB aberto direto do **Internet Archive** pela ficha do livro. Confira a edição e a licença antes de baixar. O arquivo fica neste aparelho, fora do backup da Conta Miau.

- Registre quanto leu em porcentagem, mesmo sem saber a página. Quando houver páginas registradas, o app mostra páginas e porcentagem.
- Na ficha do livro, confira a prévia e escolha se quer trocar a capa, a sinopse ou as duas, sem alterar seu histórico de leitura.
- A busca de capas faltantes mostra quantas capas encontrou, quantos livros ficaram sem uma correspondência segura e quantas consultas falharam. Capas já salvas não são trocadas em lote.

# Novidades — Batch 60: Livros

- Veja quantos livros você terminou na retrospectiva mensal e anual e no card compartilhável do Patinhas do Ano. A contagem usa as conclusões registradas no período, uma por livro, sem mostrar fanfics privadas. O tempo de leitura aparece separado quando foi registrado.
- Livros têm prateleiras no Descobrir e busca por título, autora, autor ou ISBN. Eles também aparecem na estante, na Lista, no Diário e em **Perfil → Biblioteca → Lendo**.
- Reordene, oculte ou recolha categorias do Início e restaure o padrão quando quiser. Toque no card para ver os detalhes ou na capa com selo para retomar a leitura. No Android, o widget **Lendo agora** mostra progresso e abre o livro.
- Anexe EPUB sem DRM, HTML ou PDF e retome de onde parou. Ajuste a aparência do EPUB e do HTML ou desligue o estilo do arquivo. Os arquivos e a posição exata ficam no aparelho, fora do backup da Conta Miau.
- Guarde fanfics numa seção privada. Ao anexar EPUB ou HTML, o app aproveita os dados que o arquivo trouxer e mostra **Abrir no AO3** quando há um link válido.
- Veja autoria, personagens, sinopse, capa e páginas quando houver dados. Você também pode criar uma ficha manual e configurar um catálogo pessoal de livros.
- Importe ou exporte livros em CSV compatível com o Papel Amassado. No Android, abra a prévia pelo menu Compartilhar. As notas e resenhas importadas ficam privadas; a exportação não inclui arquivos nem notas ou resenhas privadas.
- Desbloqueie medalhas e acompanhe metas de leitura. Desfazer uma atividade recalcula o que você conquistou. Livros podem receber indicações no Patinhas do Ano quando habilitados na edição.
- Em **Perfil → Ajustes → Catálogo e disponibilidade**, configure e teste o KOSync. A posição de leitura ainda não é sincronizada.

# Novidades — Batch 59

- Premiações com categorias em duas colunas, abertura dos detalhes das obras indicadas e botão de voto separado.
- Lista e Diário mais compactos: ordenação por seção, seleção de obras no cabeçalho e ações em lote para favoritos, fixados, status e exclusão.
- Ajustes específicos de cada aba com transição de página; Perfil mantém os ajustes gerais. FAQ atualizado com os novos caminhos.
- Central de notificações sem configurações duplicadas, com próximos lançamentos, datas e avisos das premiações na Comunidade. A sincronização social fica em Privacidade social.
- Atividades dos amigos e informações dos próximos episódios reaproveitam dados em cache, reduzindo recargas e oscilações ao trocar de aba.
- Pesquisa de obras, artistas e pessoas somente após confirmar a consulta; espaçamento mais confortável entre pesquisa, filtros e resultados.
- Welcome com sugestões opcionais de perfis para seguir, incluindo a criadora e membros da comunidade elegíveis.
- Resenhas e publicações com mais espaço e transição horizontal entre Resenhas, Publicações e Críticos.
- Estrelas originais do Miauboxd, com imagens inteiras acinzentadas quando não selecionadas.
- Avisos com ícones de desfazer, compartilhar e fechar, áreas de toque separadas e contraste adaptado ao tema.
- Rodapé dos detalhes mais compacto, lixeira vermelha com confirmação e controles de visibilidade junto à escrita de resenhas e publicações.
- Melhor correspondência dos links exatos da Steam e dos jogos do Descobrir para consultar preços disponíveis; sem misturar edições. PlatPrices retirado do escopo. Avaliações externas e preços dependem da cobertura e disponibilidade dos provedores.

# Novidades — Batch 58

- Perfil, atividades de amigos, notificações e ajustes com navegação mais fluida, cache de dados e atualização por gesto.
- Foto de perfil com prévia circular, ajuste de enquadramento e zoom antes de salvar.
- Cancelar a edição de uma resposta preserva o rascunho que estava no campo.
- Atalhos da Lista e do Diário padronizados, carregamento visual do catálogo e melhorias nas telas pequenas e grandes.
- Resenhas com editor próprio e lápis de edição no card; respostas inline, seletor discreto de privacidade e comentários rápidos separados de episódios.
- Calendário mensal e semanal de lançamentos conhecidos e lembretes personalizados.
- Patinhas do Ano: prévia dos indicados aprovados, botão de indicação acima da capa durante o período e banner com proporção corrigida.
- Obras salvas podem ser removidas pelo ícone de confirmação, com confirmação de exclusão e opção Desfazer.
- Recuperação de capas e correspondência de metadados; notas e críticas externas quando houver dados disponíveis.
- Cards compartilháveis com título e ano de lançamento e opção de incluir a data registrada da atividade (nunca a data de compartilhamento automaticamente).
- Correções de autorização da Conta Miau para perfil, resenhas, publicações, backups e notificações; acesso confirmado em teste beta.

# Correção — edição de resenhas

- Edite ou escreva sua própria resenha pelo lápis no card de avaliações da comunidade, mantendo a nota, as reações e a sincronização da biblioteca.

# Novidades — Batch 51

- Backup privado das chaves TMDB, OMDb, RAWG, IGDB, Steam e autorizações PlayStation, restaurado no login. Credenciais expiradas ou revogadas podem exigir reconexão.

- Sair da Conta Miau protege o backup, limpa a biblioteca deste aparelho e volta ao welcome. Ao entrar novamente em uma biblioteca vazia, restaura o backup automaticamente.

- Conta Miau no welcome, com cadastro, login e recuperação de senha por código em telas que acompanham o tema do aplicativo. Primeiro backup protegido da biblioteca anterior, sem sobrescrever uma cópia diferente na nuvem.
- Perfil social opcional, busca por nome ou @username, seguidores, aprovação de solicitações e bloqueios.
- Descobrir mostra atividades recentes de amigos, com proteção contra spoilers e acesso ao feed completo.
- Resenhas e avaliações de obras e episódios podem ser públicas ou privadas. Avaliações privadas permanecem na biblioteca pessoal; o compartilhamento depende das permissões escolhidas no Perfil.
- Médias da comunidade, curtidas, respostas, menções vinculadas a perfis, notificações internas opcionais e denúncias de conteúdo ou perfil.
- Sincronização social separada dos backups pessoais, com limites de armazenamento, proteção entre contas e limpeza periódica de registros expirados.
- Menos consultas no feed e nas avaliações da comunidade; sem carregamento contínuo de atividades.
- Testes automatizados de privacidade, isolamento, autenticação, conflitos, retenção e moderação. Validação real de e-mails e do APK permanece pós-merge.

# Novidades — Batch 48

- Meu perfil no Diário e nos Ajustes: nome local opcional, estatísticas acumuladas da biblioteca e cards PNG quadrados ou Stories com a paleta do aplicativo. Nome, horas registradas, nota média e favoritos podem ser ocultados antes do compartilhamento.

- Lembretes personalizados por obra: dias da semana e horário, edição e remoção, som Miau e abertura da obra ao tocar. Respeitam as notificações gerais e são suspensos ao concluir ou abandonar uma obra.

- Mensagens de erro consistentes nos catálogos, Conta Miau, Steam, PlayStation, atualizações, backups e biblioteca. Diferencia conexão, tempo de espera, autorização, limite de consultas, dados inválidos e falha de armazenamento, sem exibir detalhes sensíveis.

- Miau Dev com indicadores resumidos de desempenho, comparação com referências selecionáveis, verificação de integridade do SQLite e histórico local de falhas por aba, com relatório JSON sem credenciais ou dados de obras.

- Avisos de exclusão e Desfazer desaparecem automaticamente após o tempo definido, com botão de fechar.
- Verificar atualizações fica acessível diretamente nos Ajustes, separado das notificações; menos cartões internos nas integrações e manutenção.

- Ajustes com ciclo de vida e estado de rolagem isolados, painéis mais compactos e menos reconstruções de configuração.
- Teste das chaves distingue credenciais recusadas, limite de consultas, conexão e indisponibilidade.
- Botão Tentar novamente nos erros de pesquisa, detalhes, Descobrir e disponibilidade.

# Novidades — Batch 47

- Novas obras começam sem status escolhido; detalhes de obras cadastradas permitem exclusão com confirmação e Desfazer. Favorito passa para um coração sobre a capa.

- Exclusão em lote de obras na Lista e no Diário, com busca, seleção de todas as exibidas, confirmação e Desfazer.
- Ilustrações específicas de gatinhos nas telas vazias de séries, filmes, animes e jogos.

- Verificação de atualizações com rota alternativa oficial do GitHub e mensagens de erro mais específicas, preservando checksum e assinatura do APK.

- A capa da biblioteca faz uma transição Hero até os detalhes, respeitando a preferência de redução de movimento.
- Desfazer disponível em favoritos, edição, exclusão, diário, jogos e detalhes de episódios, com proteção contra alterações mais recentes.
- Estrelas de avaliação com área de toque de 48 dp, ajuste de meia estrela por leitor de tela e rótulos acessíveis nas capas.
- Corrigida a persistência dos painéis de Ajustes ao alternar o tema.

- Quatro novos temas: Lavanda, Matcha, Pêssego e Céu, com modos claro e escuro.
- Modo antisspoiler opcional para episódios não assistidos e feedback tátil configurável.
- Desfazer alterações de progresso na tela de temporadas, estados vazios por categoria e cards mais compactos.
- Cards compartilháveis podem usar as cores do aplicativo; transições respeitam a redução de movimento.

# Novidades — Batch 46

- Organização interna: regras de progresso, atividades, horas e identidade separadas da interface; repositório de biblioteca, migrações, ações e Ajustes em módulos dedicados, mantendo os dados e backups compatíveis.

- Tutorial inicial em cinco telas deslizáveis, com configuração das APIs, streamings, plataformas e Conta Miau opcional. Reabra em Ajustes → Sobre e manutenção.
- Onde assistir prioriza as assinaturas selecionadas; as demais ofertas ficam em Ver mais. Selecione os streamings também nos Ajustes.

- Onde assistir: serviços agrupados pelo tipo de acesso, nomes mais curtos e expansão das demais ofertas.
- Estatísticas consultam o índice de atividades do SQLite por ano, preservando o cálculo anterior como fallback; integrações privadas compartilham uma camada de transporte sem cache público.

- Índice relacional de atividades com migração SQLite v2, preservando os backups JSON; alterações de histórico são gravadas na mesma transação.
- Registros de horas e preparação dos widgets evitam buscas repetidas; capas exibem espaço reservado durante o carregamento.
- Mensagens de erro do catálogo mais claras e compactação sem perda das imagens PNG no build Android.

- A Conta Miau reconhece a sessão já salva ao voltar aos ajustes e mostra o e-mail conectado, sem pedir login novamente durante uma sincronização.

- Mais segurança no cache: consultas autenticadas não são compartilhadas entre contas.
- Mais consistência na biblioteca: leituras e gravações seguem uma fila única, evitando dados antigos e registros reaparecendo em determinadas situações.

# Novidades — Batch 45

- Mesclagem por registro de obras, coleções, metas, medalhas e favoritos, com base comum para preservar exclusões.
- Exclusão integral da Conta Miau com confirmação escrita e senha, preservando os dados locais.

- Receba alterações da nuvem quando a biblioteca local não tiver mudanças pendentes; mescle obras de dispositivos diferentes escolhendo a versão em conflito.

- Datas, calendários e seletores usam português do Brasil.
- Ajustes organizados em seis seções recolhíveis.
- Backup automático opcional ao abrir o aplicativo e após alterações, sem sobrescrever uma revisão remota desconhecida.

- Conta Miau opcional: entre ou crie uma conta para guardar e restaurar uma cópia da biblioteca, coleções, metas e medalhas na nuvem.
- Backups protegidos por usuário, com confirmação de substituição e controle de revisão para evitar sobrescritas simultâneas.

# Novidades — Batch 44

- Descobrir ganhou filtros compactos e recolhíveis; a consulta de assinaturas distribui resultados entre séries, filmes e animes e procura disponibilidade regional de animes no TMDB.
- Metas e desafios concluídos têm aviso próprio e card compartilhável, com espaço para seus novos mascotes.

- Widgets preservam as proporções originais das imagens e adaptam o layout de capas verticais; a engrenagem tem fundo arredondado.

- Importe filmes do Letterboxd, registros de filmes e séries do Trakt e listas XML do MyAnimeList.
- Exporte e importe a biblioteca Miauboxd em CSV sem incluir credenciais.
- Confira uma prévia com novas obras, duplicatas e registros ignorados antes de importar; escolha preservar dados atuais ou preferir dados importados.

# Novidades — Batch 43

- Metas anuais e desafios pessoais agora oferecem seis sugestões prontas em cada seção, personalizáveis antes de salvar.

- Veja filmes e séries em alta na semana pelo TMDB e animes em tendência pelo AniList; jogos exibem lançamentos recentes populares, não um ranking semanal.
- Formatos de anime também são identificados pelo Jikan, e detalhes incompletos podem ser complementados pelo AniList ou pelo catálogo internacional TMDB.

- Descobrir ganhou modos Populares, Lançamentos e Para você, com recomendações locais por gênero, avaliações e histórico.
- Configure os streamings assinados e consulte as ofertas disponíveis entre as obras carregadas.
- Oculte OVAs e especiais identificados pelo AniList e aproveite gêneros adicionais nos catálogos.

# Novidades — Batch 42

- Conheça as medalhas Miauboxd no Diário: conquistas por obras concluídas, horas registradas, platinas e frequência de atividades.
- Receba um aviso ao desbloquear medalhas e compartilhe cards com gatinhos.
- Crie metas anuais e desafios pessoais, acompanhando seu progresso com os registros da biblioteca.

# Novidades — Batch 41

- Início, Lista e Diário mostram inicialmente cinco obras ou atividades por categoria na opção Todos. Use Ver mais para carregar outras cinco; ao selecionar categorias, veja a lista completa.

- Widgets maiores aproveitam o espaço com imagens de episódios já disponíveis no cache ou capas das obras. Escolha a obra pela engrenagem, sem setas, e mantenha uma seleção diferente em cada widget.

- Na Biblioteca, o coração indica favoritos, a estrela indica a nota e o alfinete fixa obras no Início. Obras sem avaliação não exibem nota zero.
- Consulte a raridade global de conquistas Steam quando disponível. A sincronização PlayStation prioriza jogos já cadastrados e a atualização manual tenta vincular todas as listas de troféus.

- Registre separadamente jogos zerados, completos em 100% e platinados.
- Consulte o progresso de conquistas e troféus sem confundir com a conclusão da história.
- Ordene conquistas por nome, obtenção ou raridade quando informada pela PlayStation.
- A sincronização Steam mantém jogos com conquistas pendentes para a próxima consulta; a atualização manual não fica limitada aos cinco primeiros jogos.

# Novidades — Batch 40

- Consulte o calendário de atividades e o mapa anual de frequência nas estatísticas.
- Veja sequências de dias ativos, recordes pessoais, gêneros mais consumidos e comparação com o período anterior.
- Registre novas sessões de filmes já assistidos e identifique episódios reassistidos sem apagar o histórico.
- Confira episódios restantes e duração conhecida de cada temporada.
- Escolha entre retrospectivas detalhada e compacta para compartilhar.

# Novidades — Batch 39

- Adicione widgets de próximo episódio, lançamentos da semana, progresso e conquistas à tela inicial do Android.
- Use as setas dos widgets para escolher a obra e toque no conteúdo para abrir o app.
- Redimensione os widgets e escolha um tema de cores nos Ajustes, com adaptação ao modo escuro do aparelho.

# Novidades — Batch 38

- Miau Dev preserva o histórico de benchmarks entre versões, sem limitar o registro às últimas 30 medições.

- Crie coleções de filmes, séries, animes e jogos na aba Lista, com capas personalizadas.
- Organize franquias e escolha a ordem das obras para assistir ou jogar.
- Adicione, remova e reorganize obras sem alterar a biblioteca original.
- Compartilhe cards ilustrados das suas coleções.

# Novidades — Batch 37

- Encontre filmes, séries, animes e jogos da sua biblioteca pela lupa no cabeçalho.
- Ordene as obras por título, nota, última atividade ou progresso e filtre por gênero, ano, avaliação e duração.
- Alterne entre lista, grade de capas e cards compactos; recolha os filtros quando quiser.
- Fixe obras no Início e selecione várias para favoritar, desfavoritar, fixar ou desafixar de uma vez.
- Sorteie uma obra da sua lista de desejos, respeitando os filtros selecionados.

# Novidades

- Carregamento de sinopses, temporadas e episódios com espaços reservados no formato do conteúdo, nos temas claro e escuro.

# Novidades

- Veja apenas as novidades da versão disponível ao atualizar pelo aplicativo.
- Recupere a duração de filmes pelo TMDB ou OMDb, inclusive ao abrir filmes já salvos, quando o catálogo disponibilizar a informação.

# Novidades

- Deslize no popup de episódio do Início para navegar entre episódios anteriores e seguintes, assistidos ou não.
- Compartilhe episódios assistidos pelo botão sobre a imagem, inclusive quando não houver data registrada.

- Melhor recuperação de cache inválido e importação de backups incompletos.
- Atualização de gêneros, ano e dados disponíveis de animes pelo Jikan.
- Capturas reais dos dois temas no README.

- Desmarque uma temporada inteira de séries e animes, inclusive parcialmente assistida, sem perder avaliações, emoções ou histórico.

- Cards de emoções com dimensões uniformes e alinhamento central.
- Botão Lançamentos alinhado à margem direita do Início.
- Documentação de instalação, integrações e testes atualizada.

- Emoções centralizadas e botão Salvar avaliação alinhado à direita.
- Ícones de ação dos cards com contraste branco no modo escuro.
- Filtre jogos por Steam, PlayStation ou sem vínculo no Início, Lista e Diário.

- Teste, edite ou remova as chaves dos catálogos nos Ajustes.
- Sincronize Steam e PlayStation manualmente e veja a última sincronização.
- Confira obras, atividades, avaliações, comentários e reações antes de restaurar backups.
- Backup compatível com a separação de plataformas e credenciais opcionais IGDB.
- Melhorias nas permissões de notificações e instalação de atualizações.
- Notificações de episódios sem duplicatas e validação do áudio original no APK.

- Veja a descrição das conquistas Steam e troféus PlayStation quando disponível, sem revelar troféus ocultos bloqueados.
- Jogos vinculados à Steam e PlayStation ficam em registros independentes, preservando o histórico pessoal original.

- Identifique jogos importados da Steam e PlayStation no Início, Lista e Diário, inclusive quando vinculados às duas plataformas.
- Abra conquistas e troféus diretamente pelo menu de ações dos jogos no Diário.

- Consulte estimativas de duração de jogos pela IGDB: história, extras e 100%, em horas e minutos. Configure suas credenciais Twitch nos Ajustes.
- Marque episódios dentro dos detalhes sem fechar o card; avalie com os gatinhos, estrelas e comentário opcional.
- Duração de filmes em horas e minutos, com alternativa OMDb quando o TMDB não informa a duração.

- Cards e filtros com ícones mais claros e capas substitutas por categoria.
- Botões com áreas de toque maiores, títulos longos mais legíveis e menus com rolagem.
- Conquistas e troféus com progresso destacado e indicação textual de bloqueio.
- Deslize a obra para revelar a lixeira; toque fora, deslize de volta ou troque de aba para fechar. A exclusão exige confirmação.
- Transições curtas com suporte à preferência de redução de movimento.
- Testes de regressão de gestos, acessibilidade e telas estreitas.

# Novidades

- Atualize os metadados de obras salvas sem perder avaliações, histórico ou emoções.
- Descobrir informa quando utiliza dados de cache vencidos.
- Limites locais de requisições podem ser reduzidos por provedor.
- Evite adicionar a mesma obra de fontes diferentes quando os identificadores oficiais correspondem, sem confundir remakes.
- Consulte troféus individuais PlayStation, incluindo platinas, com proteção de troféus ocultos.
- Filtre conquistas Steam e PlayStation entre obtidas e bloqueadas.
- Ajuste os limites de consultas de cada catálogo nos Ajustes.
- Melhoria na desconexão da PlayStation durante a renovação da autorização.
- Testes de regressão de episódios AniList, cache, navegação, histórico, conquistas e emoções.

# Novidades

- Conexão PlayStation por NPSSO com renovação automática da autorização quando disponível.
- Metadados de ano, duração, gênero e plataformas nos cards quando disponíveis.
- Acesso direto às conquistas Steam e resumo de troféus PlayStation por jogo.
- Consulta de episódios pelo AniList e associação MAL quando disponível.
- Reações por episódio com os seis gatinhos originais, comentários e avaliação.
- Botão de assistido na sinopse e emoção opcional nos cards compartilháveis.
- Correção assistida de status dos jogos Steam importados.
- Consulta complementar de quantidade de episódios de anime.

# Novidades

- Integração experimental PlayStation: consulte jogos PS4/PS5, horas e listas de troféus usando autorização da própria conta.
- Importe jogos e associe listas de troféus ou jogos existentes por identificadores, preservando notas, resenhas e histórico.
- Inclua horas, progresso de troféus e platinas nos cards compartilháveis.
- Estatísticas de horas por console, separadas das sessões manuais e da Steam.
- Autorização armazenada com segurança. A conexão pode expirar e exigir nova autorização.

# Novidades

- Integração Steam nos Ajustes: importe jogos selecionados, associe obras existentes e consulte horas e conquistas.
- Sincronização de jogos associados ao abrir o aplicativo, com intervalo de 12 horas.
- Inclua horas e conquistas Steam nos cards compartilháveis.
- Horas Steam acumuladas separadas das sessões manuais nas estatísticas.
- Credenciais armazenadas de forma segura; dados importados preservados ao desconectar.

# Novidades

- Confira os próximos lançamentos de séries e animes pelo calendário no Início.
- Veja a contagem regressiva dos próximos episódios e configure lembretes por obra.
- Receba avisos com o som de miau e abra a obra ao tocar na notificação.
- Escolha o horário do lembrete quando o catálogo só informa a data de estreia.
- A agenda é atualizada ao abrir ou voltar ao app; alarmes já agendados podem funcionar com app fechado, sujeitos às restrições do Android.
- Datas desconhecidas não geram lembretes. Datas previstas podem mudar.

# Novidades — atualizador Android (Batch 49)

- Verificação de novas versões por manifesto estático, com menos consultas ao GitHub, cache de cinco minutos e nova tentativa respeitando limites de serviço.
- Atualizações continuam sendo baixadas pelo aplicativo, com novidades da versão e verificação de integridade e assinatura antes da instalação.

- O cache de catálogos respeita também datas HTTP e intervalos de espera superiores a 24 horas informados pelos provedores, evitando consultas antes do prazo.
- A identificação de obras por IDs de catálogo preserva vínculos entre fontes e evita unir registros com identificadores incompatíveis, inclusive entre plataformas de jogos.
- Importe o ZIP completo de exportação do Letterboxd diretamente nos Ajustes, incluindo filmes vistos, lista, diário, notas e a última resenha de cada filme.

# Novidades — Batch 50

- Importação de backups e CSV com validação reforçada de progresso e registros, evitando consumo excessivo de memória por dados inválidos.
- Limpeza de cache SQLite com menos operações, preservando dados pessoais e separação dos caches.
- Ordenação da biblioteca por atividade e progresso evita recalcular históricos durante comparações; o Diário reflete edições de atividades sem manter uma cópia desatualizada.
- Conta Miau valida a sessão e interrompe operações quando a conta muda; restauração e mesclagem protegem alterações locais feitas durante a confirmação.
- Catálogo offline informa a data dos dados vencidos, respeita políticas de cache privado e preserva resultados em erros explícitos de limite de requisições.
- Atualizador protege downloads simultâneos e incompletos; widgets limitam a fila de imagens e lembretes reforçam recuperação de agendamento.
- Interface adapta navegação e avaliações a telas estreitas e texto ampliado, respeita alto contraste do Android e melhora o acesso aos campos de login.
- Licenças de código aberto disponíveis nos Ajustes e relatório automatizado de dependências e advisories no CI.
- Verificação de compilação Android em PRs com mudanças nativas e documentação consolidada de estabilidade, privacidade e manutenção.
