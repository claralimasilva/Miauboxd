# Amizades e atividades dos amigos

A interface nova substitui **Seguir**, **Seguidores** e **Seguindo** por
**Adicionar como amigo**, **Pedido enviado**, **Aceitar/Recusar** e **Amigos**.
A amizade é bilateral: só quem recebeu um pedido pode aceitá-lo. Desfazer a
amizade vale para ambos. Bloquear encerra a amizade e não a restaura ao desbloquear.

A migração preserva apenas os pares que já se seguiam nos dois sentidos com
aceite. Vínculos unilaterais viram pedidos pendentes do seguidor para a pessoa
seguida, na gaveta, sem push retroativo. A interface nova não os trata como
amizades antes do aceite. Não remover a estrutura legada antes de validar a transição.

## Incluído neste PR

- Pedidos e ações **Aceitar/Recusar** no app e no push Android. Cada ação exige
  o pedido original; um ticket expirado ou resolvido não altera a amizade atual.
- Migração de amizades recíprocas e convites unilaterais na gaveta, sem replay de push.
- Feed exclusivo de amizades aceitas, limitado pelas regras atuais de
  privacidade, conteúdo oculto, moderação e bloqueio. Aceitar amizade não
  concede por si só acesso à biblioteca privada.
- Entrega Android: novos convites somente à pessoa destinatária, e novas
  atividades de obras, publicações e avaliações/resenhas das cinco categorias
  aos amigos elegíveis. Enfileiramento e entrega respeitam amizade,
  preferências e bloqueios; não reenviam histórico. O push de atividades
  é genérico, sem título, texto, spoiler ou porcentagem.

## Verificação e ativação futura

Os testes usam contas, dispositivos e tokens fictícios em banco descartável.
Antes de habilitar em produção, testar em dois Androids com o app fechado:
novo convite, aceitar/recusar, abertura do feed, preferências, duplicatas,
remoção e bloqueio. Testar leitura ao fechar o leitor após mudar a porcentagem.

As flags `MIAU_FRIEND_INVITE_PUSH_ENABLED` e
`MIAU_FRIEND_ACTIVITY_PUSH_ENABLED` ficam **desligadas por padrão**.
O push de convites do Juntos segue o mesmo caminho com
`MIAU_JUNTOS_INVITE_PUSH_ENABLED`, também desligada por padrão. Ordem para
ativar: aplicar `batch_69_juntos_invite_push.sql`, publicar a função
`miau-android-social-push`, publicar o APK que entende o tipo 10 e só então
ligar a flag e anunciar no `CHANGELOG.md`. Um APK antigo ignora o aviso; o convite continua na caixa do app.
Só entram convites dos últimos 15 minutos; na versão Web não há push de convites.
Validar o plano de migração e manter a API legada durante a transição.
Este PR não aplica migrações, publica APK nem envia notificações reais.
