# Amizades e atividades dos amigos

A interface nova substitui **Seguir**, **Seguidores** e **Seguindo** por
**Adicionar como amigo**, **Pedido enviado**, **Aceitar/Recusar** e **Amigos**.
A amizade é bilateral: só quem recebeu um pedido pode aceitá-lo. Desfazer a
amizade vale para ambos. Bloquear encerra a amizade e não a restaura ao desbloquear.

A migração preserva apenas os pares que já se seguiam nos dois sentidos com
aceite. Vínculos unilaterais viram pedidos pendentes do seguidor para a pessoa
seguida, na gaveta, sem push retroativo. A interface nova não os trata como
amizades antes do aceite. Não remover a estrutura legada antes de validar a transição.

## Antes de disponibilizar

- Conectar solicitações e a lista de amigos à API nova; tirar os controles de
  seguir da nova interface. Na gaveta: **Fulano quer ser seu amigo(a)**,
  com **Aceitar** e **Recusar**. Validar pedido, cancelamento, aceite, recusa,
  Um pedido novo (não importado) gera push apenas para o destinatário; tocar abre o pedido.
  Ocultar o nome na prévia da tela bloqueada, e descartar se já resolvido.
  remoção e bloqueio em duas contas.
- Fazer a tela de atividades e suas consultas de detalhes reconhecerem a
  amizade aceita. Respeitar privacidade, obra oculta, moderação e bloqueios;
  não abrir bibliotecas privadas para contatos unilaterais.
- Usar como fonte do push os mesmos eventos do feed: atividades e progresso
  de obras, publicações, resenhas e avaliações, nas cinco categorias. Não
  confundir reações e respostas com novos eventos do feed; seus avisos
  atuais continuam separados.
- Gerar entrega para todos os amigos elegíveis no servidor. Revalidar amizade,
  permissões e preferências ao coletar e ao entregar. Nunca disparar histórico,
  pushes de migração ou alertas durante a leitura de cada página. Para progresso
  de livro, usar o evento de saída do leitor depois que o percentual mudar.
- Usar canal Android próprio de atividades, respeitando a opção do usuário;
  tocar no push abre o feed. Não incluir título, corpo, spoiler, percentual ou
  arquivo na mensagem do provedor.
- Testar os cinco tipos de obra, ausência de push para pedidos pendentes e
  contas unilaterais, desativação de notificações, duplicatas e remoção ou
  bloqueio antes do envio. Validar em dois dispositivos com o app fechado.

A lista de Amigos já permite remoção bilateral com confirmação. O Android
mostra Aceitar e Recusar para o convite, com um ticket local de uso único
vinculado à conta, dispositivo, pedido e prazo. Um pedido antigo não reaproveita
a ação para um vínculo diferente. Nada está habilitado em produção.

O feed de atividades entre amigos, o envio dos cinco tipos de obra e a
verificação em dois dispositivos ainda precisam estar concluídos antes de
este trabalho ser considerado pronto.

O dispatcher de convites usa `MIAU_FRIEND_INVITE_PUSH_ENABLED`, desligado
por padrão. Mantenha desligado até aplicar a migração de convites e validar
a recepção Android, ações e a abertura segura do pedido. Validar com contas
e tokens fictícios antes de considerar a habilitação.
