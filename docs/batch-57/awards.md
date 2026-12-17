# Batch 57.2 — Premiações (proposta)
A interface funciona offline, sem consulta ao catálogo ou autenticação. Troféus vetoriais provisórios, sem dependências externas. Nenhuma edição, candidato, resultado ou voto é inventado.

## Cadastro e moderação planejados
- Administrador verifica data de estreia original, tipo, evidência e aliases de catálogo antes de cadastrar obra; não confundir relançamentos ou temporadas. Para a proposta inicial, temporadas novas de obras anteriores ficam de fora até aprovação da regra.
- O SQL candidato nesta pasta não é migração de produção. O registro de identidade por edição e tipo usa UUID e aliases exclusivos; se um novo alias já pertence a outra obra, abortar e reconciliar os registros. Não deduplicar só por título. Uma obra precisa de pelo menos um alias verificado antes de aprovação; ainda será necessária validação transacional no RPC de publicação. A mesma obra pode aparecer em categorias melhor e pior, sem duplicar dentro de uma categoria.
- Cadastro de indicados começa pendente; aprovados e rejeitados são registrados pela moderação privilegiada. Nenhum cliente comum recebe grants de escrita ou leitura de rascunhos.
- Etapa 57.3 implementa leitura pública de edições/candidatos publicados, congelamento das regras e indicados, autenticação, voto, datas e apuração. Sem ativar em produção até calendário e identidade visual aprovados, testes de banco, CI e revisão.
- 2027 é previsão, não edição aberta. Não há piloto 2026 autorizado. Empate compartilhado e nenhuma vitória sem votos são propostas a ratificar.
