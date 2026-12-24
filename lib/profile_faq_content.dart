/// Local, versioned help content. Keep answers aligned with actual screens.
class ProfileFaqQuestion {
  const ProfileFaqQuestion(
    this.question,
    this.answer, {
    this.priceFeature = false,
  });
  final String question;
  final String answer;
  final bool priceFeature;
}

class ProfileFaqSection {
  const ProfileFaqSection(this.id, this.title, this.subtitle, this.questions);
  final String id;
  final String title;
  final String subtitle;
  final List<ProfileFaqQuestion> questions;
}

const profileFaqSections = <ProfileFaqSection>[
  ProfileFaqSection(
    "home",
    "Início",
    "Progresso, obras em andamento e atalhos",
    [
      ProfileFaqQuestion(
        "O que aparece no Início?",
        "Obras em andamento, próximos episódios e atalhos. Use o seletor de categorias e o botão de filtros para escolher os tipos de obra, favoritos e plataformas.",
      ),
      ProfileFaqQuestion(
        "Como registro um filme ou episódio assistido?",
        "Use a ação de progresso no card da obra e confirme o registro. Quando aparecer a avaliação, escolha as estrelas. O progresso e a atividade ficam salvos no Diário.",
      ),
      ProfileFaqQuestion(
        "Como registro uma sessão de jogo ou marco um jogo como zerado?",
        "Na ação de progresso, escolha Registrar sessão ou Zerei o jogo. Informe a duração se desejar. A sessão mantém o jogo em andamento; zerar marca a conclusão.",
      ),
      ProfileFaqQuestion(
        "Como abro os detalhes ou as opções da obra?",
        "Toque no card para abrir os detalhes. Pressione e segure a obra ou use seu menu de opções para editar, favoritar, compartilhar ou excluir.",
      ),
      ProfileFaqQuestion(
        "Onde vejo lançamentos e lembretes?",
        "Toque em Lançamentos no Início. Use o ícone de calendário para consultar as datas das obras acompanhadas e os lembretes.",
      ),
      ProfileFaqQuestion(
        "Onde estão as atividades dos amigos e as notificações?",
        "Use os atalhos de atividade dos amigos e do sino no cabeçalho do Início. As interações sociais exigem Conta Miau.",
      ),
      ProfileFaqQuestion(
        "Como desfaço um registro acidental?",
        "Use o ícone de seta curva (Desfazer) no aviso que aparece após registrar progresso. Se o aviso desaparecer, consulte o Diário e corrija o progresso nos detalhes da obra quando necessário.",
      ),
    ],
  ),
  ProfileFaqSection(
    "discover",
    "Descobrir",
    "Catálogo, pesquisa, recomendações e streaming",
    [
      ProfileFaqQuestion(
        "Como procuro e adiciono uma obra nova?",
        "Pesquise o título no Descobrir, selecione o tipo da obra, abra o resultado e escolha o status desejado. Confira se é a edição correta.",
      ),
      ProfileFaqQuestion(
        "Como escolho Populares, Em alta, Lançamentos ou Para você?",
        "Sem uma pesquisa em andamento, abra os filtros do Descobrir e escolha o modo. Para você ordena sugestões pelas suas preferências.",
      ),
      ProfileFaqQuestion(
        "Como encontro obras dos streamings que assino?",
        "Nos Ajustes do Descobrir, abra Meus streamings, selecione suas assinaturas e ative Nas minhas assinaturas. A disponibilidade depende da região e das fontes. Jogos não usam esse filtro.",
      ),
      ProfileFaqQuestion(
        "Como oculto OVAs e especiais?",
        "Ative Ocultar OVAs e especiais nos Ajustes do Descobrir.",
      ),
      ProfileFaqQuestion(
        "Como funcionam as recomendações personalizadas?",
        "Em Para você, o Aprendizado personalizado considera suas avaliações e preferências locais quando há histórico suficiente. Recalcular recomendações reconstrói a ordenação sem novas consultas ao catálogo.",
      ),
      ProfileFaqQuestion(
        "O que é a busca adaptativa?",
        "Ela aprende com os tipos de resultado que você abre. Você pode desligá-la ou usar Redefinir aprendizado da busca nos Ajustes do Descobrir.",
      ),
      ProfileFaqQuestion(
        "Como encontro usuários e artistas?",
        "Pesquise pelo nome ou @usuário e selecione Usuários ou Artistas. A busca de pessoas depende da visibilidade dos perfis e da Conta Miau.",
      ),
      ProfileFaqQuestion(
        "Como oculto ou recupero uma recomendação?",
        "Use a opção de ocultar nos resultados quando disponível. Gerencie obras bloqueadas em Ajustes > Catálogo e disponibilidade > Obras ocultas no Descobrir.",
      ),
      ProfileFaqQuestion(
        "Por que faltam resultados, capas ou sinopses?",
        "As fontes externas podem ter dados incompletos, limites de consultas ou falhas temporárias. Tente novamente com conexão e confira o diagnóstico do catálogo.",
      ),
    ],
  ),
  ProfileFaqSection(
    "list",
    "Lista",
    "Quero assistir, Quero jogar, favoritos e coleções",
    [
      ProfileFaqQuestion(
        "Qual a diferença entre Quero assistir e Quero jogar?",
        "A Lista reúne obras planejadas. Quero assistir agrupa filmes, séries e animes; Quero jogar reúne jogos. Escolha uma categoria para restringir as obras e toque em Ver todas para expandir a seção.",
      ),
      ProfileFaqQuestion(
        "Como ordeno ou filtro minhas obras?",
        "Use o botão de filtros ao lado do seletor. Há opções de ordenação por título, adições recentes, lançamento e avaliação, além de gênero, tipos e plataforma.",
      ),
      ProfileFaqQuestion(
        "Como vejo apenas favoritos?",
        "Ative Apenas favoritos nos filtros e escolha o grupo desejado. Para favoritar uma obra, use o menu de opções ou o coração nos detalhes.",
      ),
      ProfileFaqQuestion(
        "Como vejo obras nas minhas assinaturas?",
        "Configure Meus streamings no Descobrir. Na Lista, abra os filtros e ative Nas minhas assinaturas. O filtro usa somente disponibilidade regional recente já armazenada, sem consultar a biblioteca inteira. Abra Onde assistir nos detalhes de uma obra para atualizar suas informações e reaplique o filtro.",
      ),
      ProfileFaqQuestion(
        "Como vejo jogos em promoção?",
        "Ative Jogos em promoção nos filtros. O filtro usa descontos Steam já confirmados no cache válido, sem consultar preços automaticamente.",
      ),
      ProfileFaqQuestion(
        "Como crio uma coleção?",
        "Abra Minhas coleções > Nova coleção, dê um nome e escolha as obras. Também é possível usar Adicionar à coleção nos detalhes de uma obra.",
      ),
      ProfileFaqQuestion(
        "Como organizo uma franquia ou coleção?",
        "Edite a coleção, use Organizar como franquia e a ordem recomendada se desejar. Arraste as obras para reorganizar ou use Adicionar ou remover obras.",
      ),
      ProfileFaqQuestion(
        "Como compartilho ou excluo uma coleção?",
        "Abra a coleção e use a opção de compartilhamento para gerar sua imagem. Excluir uma coleção ou remover uma obra dela não equivale a excluir a obra da biblioteca.",
      ),
      ProfileFaqQuestion(
        "Onde estão os artistas favoritos?",
        "Abra Lista > Artistas favoritos. Você também pode consultar um artista na busca ou nas estatísticas e favoritar quando disponível.",
      ),
      ProfileFaqQuestion(
        "Como seleciono e excluo várias obras?",
        "Abra Selecionar obras, confira os itens e confirme a ação. Excluir da biblioteca remove registros locais; use apenas a remoção da coleção se quiser preservá-los.",
      ),
    ],
  ),
  ProfileFaqSection(
    "diary",
    "Diário",
    "Histórico, datas, estatísticas, conquistas e metas",
    [
      ProfileFaqQuestion(
        "Como encontro minhas atividades antigas?",
        "Abra Diário > Histórico. As atividades são agrupadas por data. Use filtros de categoria, período, gênero e avaliação; toque em Carregar mais atividades para continuar.",
      ),
      ProfileFaqQuestion(
        "Como corrijo a data em que assisti ou joguei?",
        "1. Abra Diário e selecione Histórico.\n2. Toque nos três pontinhos da atividade.\n3. Escolha Editar atividade e depois Corrigir data.\n4. Selecione a data verdadeira.\n\nA mudança é salva no Diário e mantém o episódio, a duração e o progresso da obra.",
      ),
      ProfileFaqQuestion(
        "Posso corrigir a duração de uma atividade?",
        "No Diário, abra os três pontinhos do registro e escolha Editar atividade > Registrar duração.",
      ),
      ProfileFaqQuestion(
        "Excluir um registro altera meu progresso?",
        "Não. Em Editar atividade > Excluir registro, a atividade sai do Diário e das estatísticas, mas o progresso da obra permanece.",
      ),
      ProfileFaqQuestion(
        "Como vejo finalizadas, pausadas, abandonadas e favoritos?",
        "Troque Histórico pelo grupo desejado no seletor do Diário. Não é um jogo reúne softwares classificados separadamente.",
      ),
      ProfileFaqQuestion(
        "Como vejo estatísticas e retrospectivas?",
        "Abra Minhas estatísticas. Escolha Mensal ou Anual, navegue pelos períodos e alterne entre Detalhada e Compacta. Use Compartilhar retrospectiva para gerar uma imagem.",
      ),
      ProfileFaqQuestion(
        "Por que horas manuais e importadas são separadas?",
        "As horas acumuladas da Steam e PlayStation não informam necessariamente a data de cada sessão. As estatísticas distinguem registros manuais, sincronizados e intervalos sem período preciso.",
      ),
      ProfileFaqQuestion(
        "Onde vejo os artistas mais assistidos?",
        "Abra Minhas estatísticas > Artistas mais assistidos. Filtre por período, tipo de obra e função.",
      ),
      ProfileFaqQuestion(
        "Como funcionam conquistas e metas?",
        "Abra Conquistas Miauboxd para consultar medalhas e metas pessoais. Escolha ou personalize uma sugestão de meta, acompanhe o progresso e compartilhe conclusões quando desejar.",
      ),
      ProfileFaqQuestion(
        "O que é Patinhas do Ano?",
        "É a campanha de retrospectiva e premiações do Miauboxd. Abra o atalho quando estiver disponível; as opções dependem da edição vigente.",
      ),
    ],
  ),
  ProfileFaqSection(
    "profile",
    "Perfil",
    "Conta, amigos, privacidade e cartão pessoal",
    [
      ProfileFaqQuestion(
        "Como configuro meu perfil online?",
        "Entre na Conta Miau e abra Configurar perfil online ou Editar perfil. Escolha username, nome de exibição, biografia e as opções de avatar ou foto.",
      ),
      ProfileFaqQuestion(
        "Como sigo alguém ou vejo meus seguidores?",
        "Pesquise pelo @usuário e abra o perfil para seguir. No seu Perfil, toque nos contadores de seguidores/seguindo ou em Amigos. Perfis que exigem aprovação podem gerar solicitações.",
      ),
      ProfileFaqQuestion(
        "Onde vejo a atividade dos amigos?",
        "Abra Perfil > Atividades ou o atalho no Início. A visualização depende das permissões de quem você segue.",
      ),
      ProfileFaqQuestion(
        "Como controlo quem vê minhas obras e avaliações?",
        "Abra Perfil > Ajustes > Privacidade social. Confira as opções de perfil, busca pelo username, biblioteca, progresso, avaliações e atividades. Alterar a privacidade não apaga dados locais.",
      ),
      ProfileFaqQuestion(
        "Como escondo uma obra do perfil?",
        "Abra Perfil > Ocultas e gerencie as obras que não deseja compartilhar. Isso não exclui a obra da biblioteca.",
      ),
      ProfileFaqQuestion(
        "Como compartilho meu perfil ou cartão pessoal?",
        "Use Compartilhar para enviar o link do perfil online. Abra Cartão do perfil para gerar a imagem do cartão.",
      ),
      ProfileFaqQuestion(
        "Como sincronizo a biblioteca com meu perfil?",
        "Abra Perfil > Ajustes > Privacidade social. Ative ou desative Sincronização social automática e toque em Salvar privacidade. Para atualizar manualmente, use Sincronizar agora nessa mesma tela. O backup pessoal da nuvem é separado.",
      ),
      ProfileFaqQuestion(
        "Preciso de uma Conta Miau?",
        "Não para manter uma biblioteca local. Backup na nuvem, comunidade e outras funções autenticadas exigem conta.",
      ),
      ProfileFaqQuestion(
        "Onde encontro este guia?",
        "Abra Perfil e toque no ícone de informação circular ao lado da engrenagem. O FAQ funciona offline, mesmo sem conta.",
      ),
    ],
  ),
  ProfileFaqSection(
    "search",
    "Busca da biblioteca",
    "Pesquisa global, visualização e sorteio",
    [
      ProfileFaqQuestion(
        "Como encontro uma obra que já salvei?",
        "Toque na lupa do cabeçalho. Pesquise pelo título e use as categorias, ordenação e filtros. Usuários e Artistas são categorias de pesquisa online.",
      ),
      ProfileFaqQuestion(
        "Como troco a visualização dos resultados?",
        "Use Alternar visualização para mudar a apresentação. Os filtros e a ordenação são controles separados.",
      ),
      ProfileFaqQuestion(
        "Como fixo obras ou favorito várias de uma vez?",
        "Use a ação de fixar na busca quando disponível. Para favoritos, selecione os resultados e use Favoritar ou Desfavoritar.",
      ),
      ProfileFaqQuestion(
        "Como sorteio o que vou assistir ou jogar?",
        "Na busca, toque em Sortear obra da lista e abra a obra sorteada se desejar.",
      ),
      ProfileFaqQuestion(
        "Como seleciono vários resultados?",
        "Use a seleção e Selecionar visíveis. Confira os filtros ativos antes de aplicar ações em lote.",
      ),
    ],
  ),
  ProfileFaqSection(
    "works",
    "Detalhes das obras",
    "Status, metadados, avaliações e opções",
    [
      ProfileFaqQuestion(
        "Como adiciono uma obra manualmente?",
        "Use Nova obra, o botão de mais, e preencha os dados. Para obras do catálogo, prefira Descobrir para obter metadados automaticamente.",
      ),
      ProfileFaqQuestion(
        "Como altero o status de uma obra?",
        "Abra seus detalhes e toque em Status da obra. Escolha o status desejado e salve. Planejadas vão para a Lista, em andamento para o Início e os status encerrados ficam acessíveis pelo Diário.",
      ),
      ProfileFaqQuestion(
        "Como edito título, sinopse ou progresso?",
        "Abra a edição da obra. Os campos disponíveis dependem do tipo e da origem. Para atualizar dados de catálogo, use Atualizar metadados nas opções.",
      ),
      ProfileFaqQuestion(
        "Como favorito, adiciono à coleção ou compartilho?",
        "Use os botões de coração, mais para coleção e compartilhar junto à capa ou banner, quando disponíveis. Compartilhar card gera uma imagem da atividade; compartilhar link envia a referência da obra.",
      ),
      ProfileFaqQuestion(
        "Como avalio ou escrevo uma resenha?",
        "Nos detalhes, use as estrelas, emoções e resenha que estiverem disponíveis. Salve a avaliação e confira a privacidade antes de publicar na comunidade.",
      ),
      ProfileFaqQuestion(
        "Como vejo elenco, créditos e informações externas?",
        "Em obras identificadas pelo catálogo, consulte os créditos, duração, notas externas e links de origem quando disponíveis.",
      ),
      ProfileFaqQuestion(
        "Como vejo onde assistir?",
        "Nos detalhes de uma obra importada, consulte a disponibilidade de streaming quando oferecida. Confira a região em Ajustes. O Miauboxd não reproduz o conteúdo.",
      ),
      ProfileFaqQuestion(
        "Como excluo uma obra?",
        "Use Excluir obra nas opções e confira a confirmação. Excluir remove os registros locais. Para parar de acompanhar sem excluí-la, altere o status.",
      ),
    ],
  ),
  ProfileFaqSection(
    "episodes",
    "Séries, animes e episódios",
    "Temporadas, progresso e antisspoiler",
    [
      ProfileFaqQuestion(
        "Como acompanho os episódios?",
        "Nos detalhes da obra, abra Temporadas e episódios. Selecione o episódio, abra a prévia e marque como assistido.",
      ),
      ProfileFaqQuestion(
        "Como corrijo episódios vistos?",
        "Ajuste Episódios vistos nos detalhes quando disponível. Ao marcar um episódio posterior, confira a confirmação sobre anteriores, se aparecer. As datas dos registros podem ser corrigidas no Diário.",
      ),
      ProfileFaqQuestion(
        "Como navego entre episódios?",
        "Use Episódio anterior e Próximo episódio ou deslize entre as prévias, quando disponível.",
      ),
      ProfileFaqQuestion(
        "Como avalio, comento ou favorito um episódio?",
        "Na prévia, use estrelas, emoções, comentários e favoritos conforme as opções exibidas. Salve a avaliação. Consulte episódios favoritos pelos filtros.",
      ),
      ProfileFaqQuestion(
        "Como evito spoilers de episódios não vistos?",
        "Ative Modo antisspoiler em Ajustes > Experiência de uso. Títulos, imagens e sinopses de episódios não assistidos ficam protegidos.",
      ),
      ProfileFaqQuestion(
        "Como compartilho um episódio específico?",
        "Use o compartilhamento da prévia ou Diário > Histórico > Compartilhar atividade no registro correspondente. Assim o card usa a data daquele episódio.",
      ),
    ],
  ),
  ProfileFaqSection(
    "games",
    "Jogos e preços",
    "Sessões, plataformas, conquistas e ofertas",
    [
      ProfileFaqQuestion(
        "Como diferencio uma sessão de um jogo concluído?",
        "Use Registrar sessão para registrar tempo jogado e continuar acompanhando; Zerei o jogo para concluir. Ajuste o progresso da história nos detalhes quando aplicável.",
      ),
      ProfileFaqQuestion(
        "Como separo Steam e PlayStation?",
        "Confira a plataforma e a identidade da obra ao importar ou associar jogos. Use os filtros de plataforma para localizar cada versão.",
      ),
      ProfileFaqQuestion(
        "Como classifico um software que não é jogo?",
        "Nos detalhes, selecione Não é um jogo em Status da obra.",
      ),
      ProfileFaqQuestion(
        "Onde vejo conquistas, troféus e horas?",
        "Use Conquistas e troféus nas opções de um jogo vinculado a uma integração compatível. Os dados dependem das permissões e sincronização da plataforma.",
      ),
      ProfileFaqQuestion(
        "Como vejo estimativas de duração?",
        "Nos detalhes do jogo, consulte a estimativa de duração quando o catálogo tiver dados. É uma referência, não uma previsão exata do seu tempo.",
      ),
      ProfileFaqQuestion(
        "Como comparo preços de jogos?",
        "Nos detalhes de jogos identificados pela Steam, procure Onde comprar • PC (Brasil). Quando disponível, mostra preços Steam pelo IsThereAnyDeal e outras ofertas pelo GG.deals em Ver mais. Confira a validade e a data de consulta.",
      ),
      ProfileFaqQuestion(
        "Por que um jogo não tem preço?",
        "A consulta exige identificação Steam exata, fonte disponível e saldo de consultas. Ofertas vencidas e cache desatualizado não confirmam promoções.",
      ),
      ProfileFaqQuestion(
        "Como configuro alertas de preço?",
        "Se a função estiver liberada na sua versão, abra as opções de um jogo em Quero jogar > Alertas de preço. Ative os avisos e defina um preço-alvo se desejar. Requer Conta Miau.",
        priceFeature: true,
      ),
    ],
  ),
  ProfileFaqSection(
    "community",
    "Comunidade e resenhas",
    "Publicações, respostas, reações e privacidade",
    [
      ProfileFaqQuestion(
        "Como publico uma resenha?",
        "Abra uma obra ou episódio e use a opção de escrever resenha. Confira a privacidade e confirme a publicação.",
      ),
      ProfileFaqQuestion(
        "Como edito ou excluo minha publicação?",
        "Abra o menu da sua publicação e escolha Editar publicação ou Excluir publicação. Confirme a alteração.",
      ),
      ProfileFaqQuestion(
        "Como reajo ou respondo?",
        "Use os botões de curtida ou reação e de comentário/resposta oferecidos. Abra a conversa para consultar as respostas. Interações online exigem Conta Miau.",
      ),
      ProfileFaqQuestion(
        "Como evito spoilers em resenhas?",
        "Use a opção de marcar como spoiler ao publicar ou sinalizar uma resenha, quando disponível. Conversas protegidas podem exigir confirmação para revelar.",
      ),
      ProfileFaqQuestion(
        "Como oculto, denuncio ou bloqueio?",
        "Use as opções de ocultar ou denunciar na publicação e os controles de bloqueio ou denúncia do perfil quando disponíveis.",
      ),
      ProfileFaqQuestion(
        "Qual a diferença entre avaliação local e publicação?",
        "Notas, emoções e resenhas podem ficar salvas na biblioteca. A publicação online depende de conta, privacidade e sincronização.",
      ),
    ],
  ),
  ProfileFaqSection(
    "notifications",
    "Lançamentos e notificações",
    "Calendário, lembretes, avisos e canais Android",
    [
      ProfileFaqQuestion(
        "Como vejo o calendário?",
        "No Início, toque em Lançamentos > Abrir calendário. As datas previstas podem mudar conforme o catálogo.",
      ),
      ProfileFaqQuestion(
        "Como configuro lembretes personalizados?",
        "Nos detalhes da obra, configure Lembrete personalizado e escolha dias e horário. Consulte Ajustes > Alertas e lembretes > Lembretes por obra para revisar.",
      ),
      ProfileFaqQuestion(
        "Como recebo avisos de episódios novos?",
        "Acompanhe a obra e confira suas preferências de lançamento. Permita notificações no aparelho para avisos na gaveta quando suportado.",
      ),
      ProfileFaqQuestion(
        "Onde vejo e marco notificações como lidas?",
        "Abra o sino no Início e escolha Lançamentos ou Comunidade. Abra uma notificação ou use Marcar todas como lidas. Puxe para baixo para atualizar.",
      ),
      ProfileFaqQuestion(
        "Como ativo os avisos sociais ou resumo semanal?",
        "Ao permitir notificações no Android, o Miauboxd ativa os avisos da sua Conta Miau automaticamente, respeitando suas preferências anteriores. Na engrenagem do Início, abra Notificações da comunidade e premiações para ajustar os avisos da conta na gaveta, sociais, resumo semanal e premiações. Não é necessário ativar avisos de preço de todos os jogos: configure os que deseja acompanhar.",
      ),
      ProfileFaqQuestion(
        "Como desativo apenas uma categoria no Android?",
        "Em Ajustes do Início > Notificações da comunidade e premiações, abra Categorias no Android. Escolha os canais que deseja receber, como lançamentos, lembretes, atividades de amigos, curtidas, respostas, menções e promoções. Os canais que você desativou continuam desativados.",
      ),
      ProfileFaqQuestion(
        "Onde aparecem promoções?",
        "Quando o recurso estiver liberado, use a categoria Promoções no sino. O canal Promoções de jogos permite controlar os avisos no Android separadamente.",
        priceFeature: true,
      ),
      ProfileFaqQuestion(
        "O que faço se uma notificação não chegar?",
        "Confira as permissões, os canais do Android, preferências do sino e conexão da Conta Miau. As datas dependem das fontes. A entrega na gaveta varia por plataforma.",
      ),
    ],
  ),
  ProfileFaqSection(
    "sharing",
    "Cards e compartilhamento",
    "Imagens, datas, links e retrospectivas",
    [
      ProfileFaqQuestion(
        "Como compartilho a data verdadeira de uma atividade?",
        "Abra Diário > Histórico, toque nos três pontinhos e escolha Compartilhar atividade. O card usa a data daquele registro, inclusive se foi corrigida. Mantenha Incluir data da atividade ativado.",
      ),
      ProfileFaqQuestion(
        "Posso mudar a data apenas no card?",
        "Sim. Use Alterar data do card ou Escolher data, se não houver registro. Isso não altera o Diário. Use Usar data do histórico para restaurar a data original quando disponível.",
      ),
      ProfileFaqQuestion(
        "Como compartilho sem mostrar a data?",
        "Na tela do card, desative Incluir data da atividade. A data permanece salva no Diário.",
      ),
      ProfileFaqQuestion(
        "Como personalizo a imagem?",
        "Na prévia, escolha formato, cores e os itens que deseja mostrar, como avaliação, resenha, emoção, duração e conquistas. As opções variam por tipo de obra.",
      ),
      ProfileFaqQuestion(
        "Qual a diferença entre card e link?",
        "O card é uma imagem personalizável. O link abre a referência da obra ou perfil no Miauboxd quando disponível. O ano no título corresponde ao lançamento, não à data de consumo.",
      ),
      ProfileFaqQuestion(
        "Como compartilho uma medalha, meta, coleção ou retrospectiva?",
        "Use as opções de compartilhamento de Conquistas Miauboxd, metas, coleções ou Minhas estatísticas e confira a prévia.",
      ),
    ],
  ),
  ProfileFaqSection(
    "settings",
    "Ajustes",
    "Aparência, antisspoiler, widgets e manutenção",
    [
      ProfileFaqQuestion(
        "Como mudo as cores e o modo claro ou escuro?",
        "No Perfil, abra Ajustes > Aparência e escolha a paleta e o modo Automático, Claro ou Escuro. Automático acompanha o sistema.",
      ),
      ProfileFaqQuestion(
        "Como altero antisspoiler e vibração?",
        "Abra Experiência de uso e ajuste Modo antisspoiler e Feedback tátil.",
      ),
      ProfileFaqQuestion(
        "Como adiciono widgets à tela inicial?",
        "No Android, abra a seleção de widgets do sistema, procure Miauboxd e escolha um disponível. Consulte Ajustes > Alertas e lembretes.",
      ),
      ProfileFaqQuestion(
        "Como instalo o Miauboxd no iPhone ou navegador?",
        "Na versão web, abra Aplicativo e armazenamento > Instalar Miauboxd. No Safari do iPhone/iPad, toque em Compartilhar > Adicionar à Tela de Início. Em outros navegadores, use a opção de instalação oferecida.",
      ),
      ProfileFaqQuestion(
        "Como vejo o tutorial de novo?",
        "Abra Aplicativo e armazenamento > Ver tutorial novamente.",
      ),
      ProfileFaqQuestion(
        "Como recarrego sem apagar a biblioteca?",
        "Use Recarregar aplicativo em Aplicativo e armazenamento. Evite limpar os dados do aplicativo no sistema sem backup.",
      ),
      ProfileFaqQuestion(
        "O que acontece se limpar o cache de episódios?",
        "Os detalhes serão consultados de novo quando necessário. Favoritos, avaliações, registros e progresso são preservados.",
      ),
      ProfileFaqQuestion(
        "Como vejo a versão e verifico atualizações?",
        "Abra Sobre o Miauboxd e confira a versão e as opções de atualização disponíveis no seu sistema. Nessa seção também ficam licenças e créditos.",
      ),
    ],
  ),
  ProfileFaqSection(
    "account",
    "Conta Miaus",
    "Login, nuvem, restauração e importação",
    [
      ProfileFaqQuestion(
        "Como crio uma conta ou entro?",
        "Abra Perfil ou Ajustes > Conta Miau. Escolha Continuar com Google ou entrar/criar conta com e-mail e siga a confirmação solicitada.",
      ),
      ProfileFaqQuestion(
        "Qual a diferença entre backup e sincronização social?",
        "O backup preserva os registros para recuperação. A sincronização social publica apenas os dados permitidos pela privacidade. Uma não substitui a outra.",
      ),
      ProfileFaqQuestion(
        "Como faço backup na nuvem?",
        "Entre na Conta Miau e use Enviar backup. Você pode ativar Backup automático. Confira a conta conectada e se o envio terminou.",
      ),
      ProfileFaqQuestion(
        "Como recupero dados em outro dispositivo?",
        "Entre na mesma conta e use Restaurar backup. Se houver dados nos dois aparelhos, confira Mesclar dispositivos e a prévia antes de confirmar.",
      ),
      ProfileFaqQuestion(
        "Como exporto meus dados?",
        "Em Conta Miau, use Exportar backup ou Exportar CSV. O CSV não inclui credenciais. A inclusão de chaves no backup é opcional; guarde o arquivo em local seguro.",
      ),
      ProfileFaqQuestion(
        "Como importo backup ou dados de outro serviço?",
        "Use Importar backup ou Importar de outros serviços. Confira formatos, prévia e a opção de mesclar ou substituir.",
      ),
      ProfileFaqQuestion(
        "Como saio da conta, excluo backup ou excluo a conta?",
        "Use a opção correspondente em Conta Miau e nuvem. Excluir Conta Miau é diferente de excluir um backup e pode afetar a conta compartilhada. Leia a confirmação.",
      ),
      ProfileFaqQuestion(
        "Como recupero dados se perder o celular?",
        "Restaure pela Conta Miau ou use Perfil > Ajustes > Importar e exportar para recuperar um arquivo local. Dados que existiam somente no aparelho perdido podem não ser recuperáveis.",
      ),
      ProfileFaqQuestion(
        "Como protejo meus dados e credenciais?",
        "Confira Proteger dados deste aparelho em Conta Miau e nuvem. Não compartilhe senhas, códigos de confirmação ou credenciais de integração.",
      ),
    ],
  ),
  ProfileFaqSection(
    "integrations",
    "Catálogos e integrações",
    "APIs, Steam, PlayStation e região",
    [
      ProfileFaqQuestion(
        "Preciso cadastrar chaves das APIs?",
        "O Catálogo Miau compartilhado funciona sem conta quando disponível. Chaves pessoais compatíveis podem ampliar o limite. Confira Ajustes > Catálogo e disponibilidade.",
      ),
      ProfileFaqQuestion(
        "Como completo capas e sinopses?",
        "Em Perfil > Ajustes > Catálogo e disponibilidade, use Revisar capas e sinopses para escolher dados de uma obra. Buscar capas de livros tenta preencher em lote as capas que faltam na biblioteca.",
      ),
      ProfileFaqQuestion(
        "Quais fontes são utilizadas?",
        "Filmes e séries: TMDB, OMDb e TVmaze. Animes: AniList, Tenrai/MyAnimeList e fontes complementares. Livros e mangás: Open Library, Google Books, BrasilAPI, Apple Books, Project Gutenberg, AniList, Tenrai/MyAnimeList e Kitsu. Jogos: RAWG e IGDB, com GG.deals, IsThereAnyDeal e OpenCritic quando disponíveis.",
      ),
      ProfileFaqQuestion(
        "Como configuro chaves pessoais?",
        "Em Catálogo e disponibilidade, abra Filmes e séries, Animes ou Jogos. Siga as instruções das fontes e preencha apenas os campos oferecidos.",
      ),
      ProfileFaqQuestion(
        "O que faço ao atingir o limite de consultas?",
        "Evite repetir buscas. Uma Conta Miau ou chaves pessoais compatíveis podem ampliar o acesso conforme as regras. Consulte Limites de consultas e Diagnóstico das APIs.",
      ),
      ProfileFaqQuestion(
        "Como mudo a região ou recupero capas e sinopses?",
        "Em Catálogo e disponibilidade, ajuste a região e use Completar capas e sinopses para revisar obras incompletas manualmente.",
      ),
      ProfileFaqQuestion(
        "Como vinculo a Steam?",
        "Abra Ajustes > Integrações de jogos > Integração Steam. Informe Steam API Key e SteamID64 conforme as instruções e sincronize. Os dados dependem da privacidade da conta Steam.",
      ),
      ProfileFaqQuestion(
        "Como vinculo a PlayStation?",
        "Abra Integração PlayStation, siga Obter NPSSO na Sony e sincronize. NPSSO é uma credencial sensível; não envie a outras pessoas.",
      ),
      ProfileFaqQuestion(
        "Como atualizo horas, conquistas e troféus?",
        "Em Integrações de jogos, sincronize o provedor. Se necessário, associe o jogo importado a um existente. Confira as correspondências para evitar duplicatas.",
      ),
      ProfileFaqQuestion(
        "Por que a sincronização não trouxe todos os dados?",
        "Confira a credencial, privacidade do provedor, conexão e correspondências. Não apague a biblioteca apenas porque o serviço externo falhou.",
      ),
    ],
  ),
  ProfileFaqSection(
    "awards",
    "Premiações da comunidade",
    "Indicações, votos e resultados",
    [
      ProfileFaqQuestion(
        "Como acesso as premiações?",
        "Abra Descobrir > Premiações da comunidade quando disponível. Consulte Regulamento e calendário para saber as datas da edição.",
      ),
      ProfileFaqQuestion(
        "Como vejo ou sugiro indicados?",
        "Abra a premiação e escolha a categoria. Use Indicar uma obra no período de indicações, quando disponível. Sugestões podem passar por moderação.",
      ),
      ProfileFaqQuestion(
        "Como voto e vejo os vencedores?",
        "Entre na Conta Miau e abra a categoria durante a votação. Após o encerramento, consulte Vencedores ou Resultados e histórico de edições.",
      ),
      ProfileFaqQuestion(
        "Quais são as regras da premiação?",
        "Consulte Regulamento e calendário: elegibilidade, moderação, privacidade, empate e ausência de votos. Não há apostas ou prêmio financeiro.",
      ),
    ],
  ),
];
