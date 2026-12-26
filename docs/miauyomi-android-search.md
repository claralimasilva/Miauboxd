# Busca local no Miauyomi (Android)

O contrato do receptor é o PR Miauyomi #28, HEAD c2ff95704e49f78bd8ae04ee97b184b341d5ff05.
A ação na ficha envia o nome da obra, mesmo quando há um ID público, após confirmação. O contrato de baixo nível ainda aceita ID qualificado (AniList, MAL, Kitsu). IDs são chaves para pesquisa e não comprovam vínculo ou edição. Não há ação open, mutação, login, dados de conta ou fallback de busca. O retorno positivo informa apenas o despacho aceito pelo Android.

A política do emissor exige pacote app.clarals.mangaswipe, versão mínima 89 (2.0.6), um único certificado atual com SHA-256 exato, e Activity exportada e habilitada que responda à ação e URI de pesquisa v1. O método nativo retorna um estado de despacho tipado, não um booleano: `update_required`, `not_found`, `untrusted` ou `route_unavailable` distinguem essas falhas, e apenas `dispatched` indica que o Android aceitou o Intent. O helper Flutter de compatibilidade considera somente despacho positivo como sucesso.

## Proveniência do certificado

O APK público arm64 oficial da release miauyomi-v2.0.5, asset Miauyomi-arm64-v8a-v2.0.5.apk, foi baixado pela URL oficial do GitHub e comparado ao digest publicado:
- tamanho: 37442807 bytes;
- SHA-256 do APK: 7f4e4342971a4a15fec9784f0e047a5991cd1352302dd2cef8038da8e83a65df;
- leitura do APK Signing Block (magic APK Sig Block 42), esquema v2, único signer, primeiro certificado X.509 DER;
- SHA-256 do certificado: 486e4018e34555118721e899bf2fae8010b2375e891c52444f22cfc4d93562ac.

A comparação do digest vincula o certificado aos bytes do asset publicado. A instalação e validação criptográfica do APK são responsabilidades do Android; o emissor usa os certificados atuais retornados pelo PackageManager. Não aceita rotação automaticamente.

## Validação

Testes Flutter focados abrangem consentimento, UI Android, mensagens ao canal e falha honesta; o teste Python compila e executa a política Java real para certificado correto/incorreto, múltiplos, ausentes e versão antiga. A checagem estática confirma a ligação com o Android; não prova despacho em aparelho. A versão 2.0.6 oficial e a interoperabilidade entre aplicativos ainda precisam ser confirmadas fisicamente.

## Correção após teste físico da 1.0.170

O botão de ficha procura pelo nome exibido e a tela do Miauyomi o mantém editável. O Android retorna diagnóstico sem dados da obra: `not_found`, `update_required`, `untrusted`, `route_unavailable`, `invalid_request`, `launch_failed` ou `dispatched`. A assinatura é verificada mesmo em versões antigas; só uma instalação não encontrada ou antiga com assinatura correta recebe a opção explícita Baixar/Atualizar. Essa opção abre apenas a página oficial fixa da Central Miau `https://miauyomi.vercel.app/` escolhida pela pessoa, não pesquisa na web nem transmite título ou ID. Falhas aparecem em diálogo acima da ficha; `dispatched` não prova que a pesquisa encontrou uma obra. A causa física ainda deve ser identificada pelo diagnóstico; nenhuma falha de pacote/assinatura foi presumida sem aparelho.

## Candidato após relato de retorno imediato ao Miauboxd (1.0.171)

O emissor solicita NEW_TASK e SINGLE_TOP, sem limpar nem reordenar a pilha. O MainActivity da versão 2.0.7 recusa instâncias fora da raiz; a ausência de NEW_TASK explica uma abertura na pilha do Miauboxd seguida de retorno imediato. O despacho positivo continua sendo apenas aceitação pelo Android. A pesquisa com o leitor do Miauyomi aberto não é garantida pelo SINGLE_TOP; o ensaio de dois apps descartáveis em `docs/miauyomi-handoff-lab/` é necessário antes de afirmar sucesso físico.
