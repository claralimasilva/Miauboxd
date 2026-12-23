# Miauboxd · Com amigos (candidato)

A migração `supabase/sql/batch_62_friends_work_progress.sql` depende de
`batch_61_friendships.sql`. Não é uma migração aplicada nem liga push.
RLS fica ativa e as tabelas privadas não são diretamente acessíveis a clientes.
Os quatro RPCs exigem um perfil da Conta Miau não anônimo, não moderado.

- `miauboxd_friends_work_list(p_work_key)`: omitido/`null` para a caixa geral,
  ou chave do catálogo para obter as rodas relacionadas. Até 50 por chamada.
  Retorna `group_id,work_key,kind,title,owner_id,owner_name,state,participants`.
  Um convite pendente aparece apenas na caixa da pessoa convidada, sem a
  lista de participantes nem progresso. O progresso vem de participantes
  aceitos e somente entre amizades vigentes e não bloqueadas.
- `miauboxd_friends_work_invite(p_other,p_work_key,p_kind,p_title)`:
  retorna o ID da roda, única por anfitrião e chave da obra. Derive chave
  e título de uma entrada vinculada ao catálogo; não use ID local, notas,
  título personalizado, arquivos, links ou fanfic privada. A chave é
  `tipo:fonte:id`, com segmentos adicionais permitidos.
  Chamar de novo para quem não entrou (pendente ou recusado) renova o convite,
  com 5 minutos entre envios e até 3 reenvios em 24 horas por pessoa e obra
  (`batch_71`). Quem já entrou não muda, e a resposta não revela recusa.
- `miauboxd_friends_work_respond(p_group,p_accept)`: aceita ou recusa o
  próprio convite. `false` também permite sair de uma roda aceita. Recriar
  uma amizade não ressuscita consentimentos vinculados à relação anterior.
- `miauboxd_friends_work_progress(p_group,p_progress)`: escreve ou retira
  somente o próprio progresso mediante ação explícita; `null` retira a
  autorização. Formatos fechados: `{"season":2,"episode":3}` para série/anime;
  `{"done":true}` para filme/jogo; `{"percent":74}` para livro, se há esse
  percentual real. Nada de resenhas, notas, biblioteca ou arquivos.

Validação descartável: executar nesta ordem, em um PostgreSQL **vazio e
isolado**, `supabase/sql/tests/friends_work_progress_fixture.sql`,
`supabase/sql/batch_62_friends_work_progress.sql` e
`supabase/sql/tests/friends_work_progress_test.sql`. A fixture cria papéis e
contas fictícias; nunca use em Supabase remoto. Ainda é necessário validar
as chamadas da interface e os grants PostgREST após um rollout aprovado.
