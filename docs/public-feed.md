# Comunidade no Descobrir

Lista cronológica do que perfis públicos publicaram, sem precisar seguir ninguém (issue #181).

## O que aparece

- Resenhas, publicações e notas de perfis públicos, como já acontecia na ficha da obra para qualquer Conta Miau.
- Não aparecem: perfis privados (nem para seguidores aceitos), publicações privadas, obras ocultas, conteúdo moderado, pessoas bloqueadas em qualquer direção e o que é seu.
- **Atividades de status e episódios ficam de fora.** A política atual só as mostra a seguidores e amigos; ampliar isso exige decisão de produto.
- A lista nunca traz o texto. Ele só é pedido ao abrir, depois do aviso de spoiler, e o servidor confere o acesso de novo.
- Avaliações antigas sem data de publicação não entram, para não inventar uma data.

## Funcionamento

- `miauboxd_public_feed_v1` é somente leitura e `security invoker`: as políticas existentes continuam valendo.
- Páginas de até 20 itens com cursor de data e ID. O app devolve a data como texto, porque a Web perderia os microssegundos.
- Nada é pedido enquanto só a Pesquisa estiver aberta. Cada filtro reaproveita sua lista por 2 minutos; não há consulta periódica.
- A lista fica só em memória e é descartada ao trocar de conta ou mudar conexões.
- A capa só aparece quando a obra está na biblioteca do aparelho; as outras mostram o ícone do tipo. Assim nenhum cartão consulta catálogos externos.

## Ativação, nesta ordem

1. Aplicar `supabase/sql/batch_70_public_feed.sql`.
2. Aplicar `supabase/sql/hosted/batch_70_public_feed_oauth_scope.sql`, que libera só esta rota para a Conta Miau e para se a lista atual for diferente da esperada.
3. Só então publicar o app. Sem os passos anteriores, a Comunidade mostra um erro; o resto do Descobrir funciona.

Para desfazer: `drop function public.miauboxd_public_feed_v1(smallint,timestamptz,uuid,integer,uuid,text);`. Nenhum dado é alterado.

## Conferir em aparelho

Android e Web com duas contas: perfil público, perfil tornado privado, bloqueio nos dois sentidos, publicação apagada, troca de conta e uso sem internet.
