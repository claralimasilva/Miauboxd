# Histórico por ficha (candidato OFF)

Complementa #240 usando o modelo e a gaveta de #242, sem transportar a biblioteca.
Depois do writer candidato, `hosted_history_candidate.sql` oferece somente POST
`/rpc/miauboxd_miauyomi_history_v1` ao cliente OAuth Miauboxd do titular.
O pedido inclui ID, incarnation_id e somente os 13 campos de identidade
já usados no writer. O servidor valida via lock, consentimentos/épocas,
edição, geração e gate. Identidade local desatualizada, vínculo ausente,
ambiguidade de dois vínculos atuais ou gate OFF retorna 409, nunca sucesso
vazio falso. Só o vínculo único comprovado retorna os últimos 100 recibos,
com rótulo, chave e data de registro; sinaliza quando há mais. Nenhuma
alteração de progresso/manual, histórico ou biblioteca é feita.

O app Flutter reutiliza `MiauCloud` e a mesma gaveta de `EntryDialog` de #242,
filtrando proprietário/identidade e descartando respostas atrasadas. A flag
`MIAUYOMI_CHAPTER_HISTORY_ENABLED` inicia false. Quando habilitada com autorização,
a consulta acontece só ao abrir a gaveta de uma ficha salva e com identidade
comprovada; não cria vínculo ou consentimento. Sem retry automático; fechar
e reabrir faz nova leitura. Não exibe zero em falha. O Diário geral ainda
precisa de uma consulta de recibos autorizada, limitada e paginada por titular,
sem enumerar a biblioteca; esta etapa não promete histórico completo do Diário.
A data mostrada é a data em que o servidor registrou o capítulo, não uma
estimativa da hora de leitura offline.

A prova existente de writer agora testa também OFF, conta/app diversos,
identidade local divergente e repetição do mesmo capítulo. O novo teste Dart
verifica decodificação limitada e encarnação exata. Nenhum SQL hospedado,
migração ou ativação ocorreu. Não habilitar antes das condições de restauração,
revogação e cliente real do candidato writer.
