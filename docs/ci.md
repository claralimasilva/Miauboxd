# CI e publicação

## Ambiente e comandos

Flutter 3.50.3, Java 21. O scaffold Android é gerado pelo script de bootstrap.

```sh
bash scripts/bootstrap-android.sh
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test --coverage
flutter build apk --debug
python3 scripts/verify-notification-audio.py build/app/outputs/flutter-apk/app-debug.apk
```

### Formatação antes do commit

Ative uma vez por clone (vale só para este repositório e seus worktrees):

```sh
git config core.hooksPath .githooks
```

O hook `.githooks/pre-commit` roda `dart format` nos arquivos de lib/ e test/ incluídos no commit. Ele não bloqueia commits: sem `dart` ou sem `flutter pub get`, apenas avisa; arquivo com alterações fora do commit não é tocado. O CI também corrige chaves ausentes em `if`/`for`; para fazer o mesmo antes do envio, rode `dart fix --apply --code=curly_braces_in_flow_control_structures`. Para desativar: `git config --unset core.hooksPath`.

## Workflows

- quality-checks.yml: PRs e execução manual; formatação automática, análise, testes Dart/Python e cobertura. O job android compila APK debug quando detecta mudanças nativas, de dependências ou no workflow, ou em execução manual. O artefato android-build-report registra tamanho e hash do APK debug; não publica release nem exige segredos de assinatura. O artefato coverage contém lcov.info.
- O formatador de PRs internos usa MIAU_FORMAT_TOKEN para enviar correções à branch. Se houver commit automático, a execução do commit antigo termina como cancelada (nem falha, nem aprovada) assim que a do novo HEAD começa; conferir os checks do novo HEAD antes de mesclar. O job falha se faltar o token ou se nenhuma execução nova começar em 5 minutos. PRs externos não recebem o secret.
- O job Documentation scope verifica os dois pais e o SHA do merge sintético da PR. Para mudanças exclusivamente em README.md ou Markdown comum dentro de docs/, os checks de formatação, qualidade, Android e catálogo confirmam o escopo sem configurar Flutter/Deno, e o job web continua ignorado. Não são emitidos artefatos de validação completa. Arquivos executáveis, links simbólicos, SQL, scripts, configurações, assets, caminhos não reconhecidos, alterações mistas e execução manual continuam com as verificações normais. Em dúvida ou falta de informação, o escopo não é considerado documental.
- release.yml: push em main ou execução manual na main. Além das exclusões anteriores, pushes que alteram somente o workflow quality-checks.yml, scripts/ci_decisions.py ou scripts/test_ci_decisions.py não geram um APK oficial. Mudanças mistas e mudanças no próprio release.yml continuam acionando publicação. Formatação, análise e testes rodam antes de assinar, exceto quando o mesmo conteúdo já foi aprovado na PR (ver abaixo). Depois disso, assina, verifica certificado e áudio, gera SHA-256 e publica miauboxd.apk.
- Configure ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS e ANDROID_KEY_PASSWORD. Preserve o keystore permanente. Não utilize assinatura debug para releases.
- O versionamento usa 1.0.N e build number N, número da execução do workflow.

### Reaproveitamento da validação da PR

No fim do job quality, o artefato `verified-tree-full-<hash>` registra o conteúdo aprovado. O hash é a árvore git dos arquivos versionados logo após `flutter pub get`, mais o `pubspec.lock` resolvido, que não é versionado. Dependência nova ou mudança na main depois da PR altera o hash.

No push em main, `scripts/ci_decisions.py reuse` refaz o hash e pula formatação, análise e testes somente se o artefato veio do quality-checks.yml deste repositório (não de fork), com o job quality aprovado, todos os passos de validação completa efetivamente aprovados e o commit da PR no histórico publicado. Um check verde de escopo documental nunca permite reaproveitamento. Ausência, dúvida ou erro de API: tudo roda. Squash e rebase não mantêm o commit da PR no histórico, então validam tudo; use merge commit para aproveitar. A execução manual sempre valida tudo. Compilação, assinatura e conferência do APK nunca são puladas.

Ao mudar a versão do Flutter ou os comandos de validação, altere os dois workflows; `scripts/test_ci_decisions.py` confere isso.

## Checklist de regressão

| Área | Validação |
| --- | --- |
| Episódios e emoções | Marcação, lacunas, notas, reações, histórico, backup, seis cards uniformes. |
| Jogos | Steam/PSN separados, descrições, troféus ocultos, filtro e acesso pelo Diário. |
| Catálogo | Cache, quota, busca, fallback, ausência de rede e retorno à aba. |
| Interface | Claro/escuro, telas estreitas, texto ampliado, gestos, contraste e movimento reduzido. |
| Atualização | Versão instalada, checksum, permissões, instalação sem perda de dados. |
| Notificações | Som original no APK, horário local, duplicidade, toque e aplicativo fechado. |
| Backup | Prévia, migração, restauração e ausência de segredos por padrão. |

Os testes automatizados usam fixtures e mocks quando disponíveis. Não substituem a validação Android com credenciais reais, notificações em segundo plano, instalação de atualização assinada e compartilhamento nativo.

## Revisão do Batch 18

No Batch 18, o pipeline validava PRs sem compilar Android. A partir do Batch 50, alterações nativas também acionam build debug; a release da main exige as verificações aprovadas para o conteúdo efetivamente publicado, repetindo-as quando não há prova. Não remover os gates da release. O formatador automático pode alterar o HEAD durante uma execução; confirmar o resultado do último commit. A geração do scaffold ainda é uma limitação de reprodutibilidade. O bootstrap otimiza os PNGs da pasta assets somente quando a representação RGBA permanece idêntica e o arquivo fica menor. Meça o APK antes/depois em builds equivalentes.

Capturas reais do app devem ser produzidas em claro e escuro com a mesma versão, sem dados privados, e adicionadas ao README. Não fechar as issues funcionais somente com base em testes mock ou descrições antigas.

## Auditoria de dependências

Execute `flutter pub outdated` e `flutter pub deps --style=compact` na versão Flutter do CI. Avalie versões, licenças, changelogs e compatibilidade Android antes de atualizar cada grupo. Não substitua dependências em massa nem altere a assinatura do APK. A saída é um relatório, não prova de ausência de vulnerabilidades.

## Manifesto de atualização Android

Configure Settings → Pages → Build and deployment → Source: GitHub Actions uma vez. O job `release` gera `version.json` somente a partir do APK assinado e verificado, com tag estável, URLs fixadas à tag, SHA-256 e notas da versão. A release é criada como rascunho para carregar os três arquivos e depois publicada. O job `pages` implanta somente o manifesto, após o sucesso da publicação. Caso Pages falhe, o asset da release continua disponível; reexecute o job de deploy. Não use um `version.json` manual na main. O app atual é Android; não há PWA neste pipeline. Se uma PWA for adicionada, exclua esse manifesto do cache offline e preserve-o em cada deploy web.

O aplicativo consulta ambas as fontes e escolhe a versão numericamente mais recente, guarda o resultado por cinco minutos, respeita `Retry-After`/`X-RateLimit-Reset` (403/429) por fonte e diferencia erro de consulta de versão atualizada. Sem token no APK. O download verifica SHA-256 e o método nativo verifica pacote, assinatura e versão antes da instalação. Não há alteração no armazenamento da biblioteca ou Conta Miau. Valide em Android com dois APKs assinados consecutivos, progresso, cancelamento, falha de rede, autorização e dados preservados.

Teste do gerador: `python3 -m unittest discover -s scripts -p 'test_android_version_manifest.py'`.

## Inventário de dependências (Batch 50)

O job quality exporta o artefato dependency-audit com a árvore JSON resolvida e o pubspec.lock produzido pelo mesmo flutter pub get usado nos testes. Use-o para revisar dependências transitivas, licenças e avisos de segurança; não equivale a uma auditoria de CVEs nem altera versões. Compare somente relatórios de builds equivalentes.

### Verificação de segurança e licenças (Batch 50)

O artefato `dependency-audit` também contém `security-licenses.json`, gerado por `scripts/dependency_audit.py`. O script lê as versões da árvore resolvida e os arquivos LICENSE/LICENCE/COPYING/NOTICE das dependências instaladas, sem enviar conteúdo local à rede. Consulta OSV por nome/versão de pacotes hospedados no ecossistema Pub, em lotes de 50. SDK Flutter/Dart, dependências Gradle/Maven, assets e termos dos provedores ficam fora da consulta OSV Pub. A ausência de advisory conhecido não demonstra ausência de vulnerabilidades. Falha da consulta fica explícita em `scan_complete` e gera aviso, não bloqueia releases por indisponibilidade externa. Advisories e licenças ausentes precisam de revisão humana; não ignorar alertas. Licença ausente no diretório raiz não significa automaticamente ausência de licença.

Referências: https://dart.dev/tools/pub/security-advisories e https://google.github.io/osv.dev/post-v1-querybatch/.

## Critérios finais do Batch 50

- Conferir os jobs do HEAD mais recente do PR, incluindo Android nativo quando acionado. Um commit automático de formatação invalida o resultado anterior.
- Consultar o relatório de dependências; avisos conhecidos devem ser avaliados. Falha externa de OSV deve permanecer registrada como auditoria incompleta.
- Tamanho do APK debug não é comparável ao release assinado; não usar como percentual de redução. Para benchmarks, usar mesmo dispositivo, versão Flutter e perfil de compilação; registrar RAM/CPU/FPS estimado e P95 no Miau Dev, inicialização e navegação, com biblioteca equivalente.
- Atualizar a main somente após aprovação dos checks; não publicar debug nem alterar keystore. Validação física de atualização, notificações, launcher, duas contas, acessibilidade e screenshots fica como verificação pós-merge, conforme decisão da mantenedora.
