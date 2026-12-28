# Prova descartável de writer e geração por ficha

**Somente fixture, não implantada.** O #240 permanece com
`miauyomi_edition_generation` retornando NULL e confirmação real bloqueada.
Esta prova separada instala um ledger em PG17 descartável e importa o corpo
do upload e split do arquivo versionado `supabase/sql/batch_60_books_backup_compat.sql`.
A única adaptação da função real nessa fixture é SECURITY DEFINER com role
dedicada sem login/bypass e guarda de rota/app/método; as operações de CAS,
split e atualização do sidecar continuam no corpo original. A revisão do
backup recebe um trigger sintético de incremento porque o trigger hospedado
não está versionado. A prova não altera nenhum arquivo da cadeia de migrations.

Uma gravação local atribui `incarnation_id` (UUID v4) ao registro. O JSON da
biblioteca mantém o valor em alterações e backups. Restauração legada mantém
a ausência do campo, e a mesclagem de snapshots divergentes não herda uma
identidade só porque o ID de catálogo coincide. O split do writer v60 mantém
as fichas inteiras e grava o campo no mesmo CAS da carga.

O ledger privado, por titular e ID da ficha, mantém geração monotônica. A
assinatura incorpora o UUID da ficha e os campos brutos da edição. Um campo
ausente ou inválido deixa a geração indisponível, sem retirar dados da carga.
Alterações de progresso, histórico ou de outro registro não invalidam o vínculo
se os campos de edição permanecem iguais. Exclusão mantém tombstone, duplicidade
torna a geração indisponível; recriar a ficha idêntica em outro commit ou voltar
a uma identidade única incrementa a geração. Troca de edição incrementa antes
da confirmação seguinte. A função de geração só lê linha com assinatura não nula,
com RLS para os dois readers existentes. O recibo ainda precisa da validação de
hash, geração, consentimentos, conta, sessão, cliente e expiração já existente.

Para a prova, triggers BEFORE STATEMENT nos dois caminhos de DML tomam o mesmo
lock por conta do match/confirm/chapter antes dos locks de linha. O writer
recebe apenas os privilégios necessários com RLS; DML direto no sidecar perde
as permissões de escrita do cliente. O DELETE direto legado do pai permanece
disponível na fixture, e a cascata no sidecar registra tombstone. Ausência de
auth.uid e TRUNCATE ficam bloqueados. A prova mantém histórico do monitor
insert-only; nenhum capítulo é ainda projetado na ficha real ou histórico
Miauboxd, e nenhuma conta/serviço hospedado participa.

`test_writer_generation.py` usa a stack PostgREST/PG17 e JWTs sintéticos
preexistentes, writer real adaptado, e verifica leitura e upload da mesma carga
sem perda, revisão/CAS, revogação por geração após remoção/recriação e
duplicidade, outro owner/app, DML direto bloqueado, capítulo repetido sem
duplicação e corrida com writer segurando lock até commit. Verifica também
DELETE pai/cascata/recriação idêntica, exclusão/recriação em um único upload
e restauração de cópia legada com os mesmos dados. Após a restauração, vários
recibos e vínculos anteriores continuam obsoletos, mesmo com a volta do UUID
armazenado, e consentimentos e capítulos permanecem gravados.

Limites estritos: isto não prova que todos writers hospedados, funções,
jobs, roles administrativas, bypass RLS, réplica ou restore estejam cercados;
a prova depende de a origem atribuir outro UUID ao recriar a ficha. Um snapshot
sem UUID não comprova continuidade. Retenção de identificadores após exclusão de
conta e ledger durable fora de restore precisam de política e prova; não
promover este ledger descartável a produção. Também faltam efeitos concorrentes
em Auth OAuth real, quota de gravação, recibo em resultado truncado, identidade
canônica de capítulo, projeção no histórico, cliente Kotlin e relink explícito
que preserve leituras. Nenhuma autorização de migração, ativação ou publicação.
