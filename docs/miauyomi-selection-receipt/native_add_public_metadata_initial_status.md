# Capa pública e estado inicial de leitura (candidato)

A verificação nativa v53 recebia metadados de ID público, mas descartava a
capa; o escritor preenchia sempre poster vazio e status planned. A presença
de capítulos importados é distinta de eventos com data.

## Capa
O Edge continua verificando o ID exato em AniList, MAL/Tenrai ou Kitsu.
Extrai apenas a imagem pública publicada na resposta desse ID. URL estrita
HTTPS nos hosts já reconhecidos pelo Boxd: s4.anilist.co, cdn.myanimelist.net,
media.kitsu.app/io; caminho de imagem explícito, ID no caminho quando
aplicável, sem credenciais, porta, consulta, fragmento ou traversal.
A projeção/cache acrescenta `poster` (vazio se ausente ou inseguro).
Cache anterior sem poster é revalidado sob os limites existentes, sem
varredura ou remoção em massa. SQL repete a validação e usa o valor somente
quando cria a nova ficha do ID verificado. Não aceita capa/locator de fonte
privada enviada pelo cliente. O fluxo custom sem ID público continua sem
capa automática. O caminho de vínculo existente nunca altera a capa.
Para ficha existente sem capa, que pode ter sido removida manualmente,
usar uma ação explícita da própria obra com ID verificado e revisão CAS;
este candidato não inclui reparação em massa nem altera ficha anterior.

## Estado inicial
A proteção nativa guarda `initial_status_pending`: registros existentes
recebem false e somente novas criações recebem true. A primeira finalização
de catálogo do vínculo original (receipt exato, linhagem 1, revisão 1,
mesmo owner e edição) consome o marcador. Se há capítulos importados lidos,
a revisão do parent continua exatamente a da criação e a ficha ainda está
planned e sem progresso/histórico/nota/resenha, muda só status para active.
O CAS do parent avança a revisão uma vez, mantendo payload, identidade e
geração. Se não há leitura ou houve edição/conflito, consome sem promoção.
Não repete em revínculo, adoção de backup, replay ou versões posteriores.
Não inventa data, atividade, percentual, avaliação ou evento de diário.
Uma alteração manual existente no servidor nunca é substituída. A aplicação
local ainda usa o merge normal, que deve preservar conflitos locais.

O helper privado tem role nologin/no-bypass executável apenas pelo writer
de catálogo, valida a rota/sessão e vínculo, lê somente colunas mínimas do
catálogo e aplica o mesmo lock por owner. A guarda do parent permite nesse
caminho apenas UPDATE com payload idêntico; as proteções deferred continuam.
Nenhum outro caminho de escrita, gate ou ACL de app é ampliado.

## Prova e implantação
O fixture native existente executa a atualização após records antigos já
existirem, verifica poster válido/inseguro, primeira importação 91 variantes
com 85 lidas, promoção única sem evento, replay e alteração manual preservada.
A projeção v1 ainda conta linhas/variantes; agrupamento lógico requer a
projeção v2 separada. A validação Deno/PG17 e QA correspondente ainda precisam
de aprovação e execução. A API Edge deve ser atualizada após SQL aprovado,
preservando configuração e demais rotas. Nenhum acesso de produção foi feito
para preparar este candidato.
