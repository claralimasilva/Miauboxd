# Batch 57.3 — Votação (candidato não implantado)
Aplicar primeiro award-candidate-schema.sql e depois award-voting-candidate.sql, em ambiente isolado com a guarda OAuth existente. Sem seed, sem edição aberta. Não executar em produção antes de 57.5 e aprovação.

- Publicação congela calendário, regras e indicados. Primeira proposta limita o conjunto a obras já estreadas até a abertura, com pelo menos um alias catalográfico verificado; não inclui estreias posteriores sem revisão do calendário. Máximo 200 indicados por categoria.
- Janela semiaberta [opens_at, closes_at), horário de Brasília para configurar: 2027-11-01 00:00:00-03 e 2027-12-16 00:00:00-03. Não criar edição 2027 sem aprovação.
- Um registro por conta/categoria; work_id nulo é abstenção/retirada. Repetir a mesma escolha não altera recibo, alterações diferentes têm intervalo mínimo de dois segundos. A RLS restringe leitura ao titular e a guarda OAuth do Miauboxd. O trigger valida também chamadas REST diretas.
- Apuração administrativa bloqueia a edição, grava snapshot idempotente, não considera abstenções, empates compartilham vitória e zero votos não produz vencedor. Nenhum resultado público nesta etapa.
- A exclusão da Conta Miau remove os votos individuais via FK; o agregado já apurado não é recalculado. Nenhum dado do backup é utilizado.
- Revisar permissões de service_role, guardas existentes, concorrência, exclusão de conta, fronteiras de horário e taxa de requisições antes da implantação.

O cliente Flutter usa `--dart-define=MIAU_AWARDS_ENABLED=true` somente após implantação e validação. Desabilitado por padrão. Consulta pública uma vez ao abrir, atualização manual e leitura do recibo por categoria; busca de candidatos local, sem polling. O teste SQL candidato requer fixture isolada de autenticação/guarda e ainda não foi executado.

A retrospectiva pessoal se chama Patinhas do Ano. A integração OAuth exige liberar apenas os endpoints de recibo/voto na guarda de rotas existente, sem permitir apuração administrativa.
