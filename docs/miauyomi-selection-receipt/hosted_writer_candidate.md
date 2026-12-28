# Candidato do writer hospedado, monitor desativado

Inventário somente leitura do projeto miau-apps em 27/12/2026 (Postgres 17.12).
Não foram consultadas fichas, backups ou sessões de usuários; nenhum SQL de
alteração foi executado. O inventário confirmou:

- `public.miau_backup_revision()` e trigger ativo já incrementam revisão e
  timestamp; não instale o trigger sintético da prova.
- `miauboxd_books_backup_upload(jsonb,bigint)` usa o CAS v60, SECURITY
  INVOKER, e o splitter guarda a ficha inteira. `authenticated` tem
  SELECT/INSERT/UPDATE/DELETE direto nas duas tabelas. A sidecar tem FK
  (user_id, app_id) ON DELETE CASCADE, app_id restrito a Miauboxd e RLS de
  proprietário. O pai é compartilhado por outros aplicativos.
- O hook real `pre_request` mantém as rotas atuais; não oferece nenhuma RPC
  do monitor. `app_allowed` verifica cliente registrado, sessão OAuth atual
  do mesmo titular e consentimento não revogado, porém aceita JWT legado
  sem client_id. As RPCs do monitor continuam exigindo client_id explícito.
  Existem exatamente um cliente habilitado de cada app (Miauyomi/Miauboxd);
  os IDs e tokens não foram lidos. Não há tabelas nem roles do monitor.

## Ordem proposta, ainda NÃO autorizada para implantação

1. Revalidar metadados com `hosted_preflight.sql`, confirmar revisão e
   inventário dos writers administrativos e da restauração real. Qualquer
   diferença exige revisão, não uma tentativa de adaptar automaticamente.
2. Revisar o SQL e os privilégios no projeto gerenciado: primeiro
   `../miauyomi-monitor-candidate/auth_bridge.sql`, depois o candidato #221,
   contrato #238, `candidate.sql` (#240) e `projection.sql`, nessa ordem.
   O postgres hospedado tem USAGE no schema auth, sem grant option. O prelude
   cria dois wrappers privados, somente de leitura das claims já verificadas,
   com owner postgres e execute apenas para roles dedicadas. Nenhum grant é
   feito no schema auth. PG17 precisa do SET LOCAL createrole_self_grant para
   transferir ownership e permitir os patches posteriores pelo administrador.
   O workflow usa um role CREATEROLE sem superuser e um dono Auth separado.
   Suas transações preservam o hook atual e o consentimento inicia OFF.
   Não mesclar alterações de OAuth de outros apps nem conceder acesso ao
   backup ao Miauyomi.
3. Em janela aprovada, executar `hosted_writer_candidate.sql`. O candidato
   usa o corpo existente da função v60, adiciona verificação de POST/rota/app
   e lock antes do CAS; muda o owner para role NOLOGIN/NOBYPASSRLS dedicada.
   Restringe DML direto **apenas na sidecar**; SELECT de leitura e a API
   antiga do pai ficam intactos. Só DELETE de uma linha Miauboxd aciona
   trigger no pai; nenhum trigger de statement ou bloqueio geral de
   autenticação em outros aplicativos. A seed e os novos triggers ocorrem
   em transação, sob lock temporário. Consentimento, capítulos e histórico
   não são apagados.
4. O monitor permanece **OFF** pela tabela privada
   `miauyomi_generation_gate`; nenhuma função pública, cliente,
   authenticated ou service_role pode ligá-la. Mesmo com consentimentos
   ativos e incarnation_id válido, confirmação bloqueia. O writer normal
   continua funcionando. Nunca preencher identidade ausente a partir de
   ID/título de catálogo.
5. Depois de OTA com identidade persistente, conferir em dispositivos
   autorizados e descartáveis: writer legítimo, cliente antigo, cliente OAuth,
   revogação, troca de edição, exclusão/recriação, restore e concorrência.
   A prova foi adaptada para executar este SQL no workflow existente, sem um
   CI adicional. Só um administrador autorizado, após comprovação e autorização
   explícitas, pode ativar o gate. Não há comando de ativação neste arquivo.

A implantação OFF precisa ser uma única transação integral, retirando apenas
os BEGIN/COMMIT externos dos arquivos revisados e mantendo a ordem. Não
executar os estágios isoladamente em produção; qualquer falha deve reverter
todo o pacote, antes de expor novas rotas. O fixture executa os estágios
individuais em banco descartável.

## Limites antes de liberar

O DELETE legado da linha do pai precisa obter lock depois do lock de linha.
Se ele concorrer com v60 (lock por titular antes do CAS), PostgreSQL pode
abortar uma operação por deadlock: nenhuma alteração parcial deve ser aceita.
Futuramente é melhor encaminhar DELETE do Miauboxd por RPC que tome o lock
antes da linha; não retirar a rota legada sem atualizar clientes existentes.
Os writes antigos da sidecar que não usam o RPC ficam recusados, não recebem
downgrade automático. O fetch original não muda. Os outros apps conservam
seus privilégios no pai, inclusive manutenção sem auth.uid.

Restore administrado pode desabilitar triggers ou restaurar também o ledger,
consentimentos e gate; SQL local NÃO comprova que tal restauração está cercada.
Antes de ativar o monitor, confirmar o fluxo de manutenção real: indisponibilizar
as rotas do monitor antes e durante restore, descartar vínculos/recibos
restaurados de forma consentida sem apagar histórico, iniciar gate desligado e
exigir nova autorização. Não presumir que remover schema exposto bloqueie
tráfego até prova. Se não há janela de manutenção verificável, manter OFF.
A retenção de tombstones depois de exclusão de conta exige política explícita.
Também faltam quota de escrita, relink explícito, leitura das linhas de
capítulo para a ficha/Diário (#242) e teste final do cliente. A leitura do
monitor retorna somente os metadados já definidos; não inventa total/datas
nem prova canonicidade de chaves de capítulo de extensões.

Não é necessário contratar outro serviço para preparar/revisar esses SQLs.
Nenhuma aplicação a produção, configuração Auth ou migração hospedada foi
realizada.

## Piloto individual (candidato separado, começa OFF)

`hosted_pilot_candidate.sql` instala a restrição do singleton existente
somente com o gate desligado. Nenhum ID de conta ou ficha fica no repositório.
A policy restritiva é combinada com as policies de leitura atuais para os
quatro papéis de decisão. A prova de geração também exige a conta e o ID de
registro selecionado; o Diário aplica esse mesmo ID em cada linha. A proteção
de incarnation_id, edição, consentimento e recibo continua inalterada.
O writer de backups e as permissões dos outros apps não mudam. Os controles
de consentimento da conta, isoladamente, nunca autorizam uma ficha.

**Ativação:** somente depois do CI descartável e da aprovação de Clara sobre a
conta e a ficha exatas, revalidar identidade e geração do registro sincronizado.
O administrador deve adquirir o mesmo lock da conta
(`pg_advisory_xact_lock(hashtextextended(owner_id::text,2587396104))`) e,
na mesma transação, preencher `pilot_owner` e `pilot_record_id` e ligar
`enabled`. A ficha ainda exige consentimento individual e confirmação
do vínculo no Miauyomi; não alterar consentimentos em lote. Nenhum comando de
ativação está na migração. Não habilitar clientes globais ou de outros usuários.

**Encerramento/rollback:** na mesma transação, adquirir aquele lock, desligar
o gate e zerar os dois campos de escopo; retirar apenas a autorização da
ficha do piloto (enabled=false e nova consent_revision). Não apagar recibos,
vínculos, capítulos, geração, backups ou o histórico manual. Essa revogação
evita que reabrir o mesmo escopo reative automaticamente um vínculo antigo:
uma nova autorização e confirmação serão necessárias. Enquanto OFF, as
rotas de monitor ficam indisponíveis; os backups normais continuam intactos.
Se o piloto precisar ser reaberto depois, repetir a decisão explícita e
confirmar o registro de novo.

O teste existente do writer instala a restrição após comprovar vínculos
válidos em duas contas e duas fichas, só em PG17 descartável; verifica o gate
OFF, a única ficha permitida, denegação para as outras, o Diário filtrado,
gravação normal de backup não piloto e desligamento sem perder recibos.
