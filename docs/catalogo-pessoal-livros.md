# Catálogo pessoal de livros

1. No seu aparelho, confirme no navegador que o endereço do catálogo abre pela rede local ou VPN privada.
2. No Miauboxd, abra **Descobrir → Ajustes → Livros → Meu catálogo de livros** e salve esse endereço, sem senha ou token na URL.
3. Na ficha de um livro, toque em **Buscar no meu catálogo**. Se o catálogo não aceitar busca pelo endereço, use o botão **Copiar título para pesquisar** e cole na caixa de busca.
4. Se tiver autorização para baixar a edição, salve o EPUB e use **Anexar EPUB** nos detalhes da obra. O EPUB e o endereço do catálogo ficam no aparelho.

Catálogos que aceitam o título na URL podem usar um modelo parametrizado como `https://catalogo.exemplo/search?q={titulo}` (ou o atalho **Usar /search?q={titulo}** no formulário). O app codifica espaços e acentos e só abre o endereço quando você toca no botão, sem inferir disponibilidade pelo link. Nunca coloca título nem credenciais do catálogo na Conta Miau.

O Swarmholler padrão escuta apenas no próprio PC (127.0.0.1:8743), e sua interface não preenche a busca pela URL. Não use esse endereço no celular: primeiro configure um acesso privado e autenticado ao serviço no PC e teste pelo navegador do celular. Não exponha o serviço publicamente. O Miauboxd não hospeda catálogos, não integra BitTorrent e não inclui código do Swarmholler.
