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

## Workflows

- quality-checks.yml: PRs e pushes em main; formatação, análise, testes com cobertura e APK debug em jobs separados. O artefato coverage contém lcov.info.
- O formatador de PRs internos usa MIAU_FORMAT_TOKEN para enviar correções à branch. Se houver commit automático, conferir os checks do novo HEAD antes de mesclar. PRs externos não recebem o secret.
- release.yml: push em main ou execução manual na main. Repete formatação, análise e testes antes de assinar, verificar certificado e áudio, gerar SHA-256 e publicar miauboxd.apk.
- Configure ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS e ANDROID_KEY_PASSWORD. Preserve o keystore permanente. Não utilize assinatura debug para releases.
- O versionamento usa 1.0.N e build number N, número da execução do workflow.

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

O pipeline atual possui validação redundante em main e release, que protege a publicação. Não remover os gates sem estabelecer uma dependência verificável entre workflows para o mesmo SHA. O formatador automático pode alterar o HEAD durante uma execução; confirmar o resultado do último commit. A geração do scaffold ainda é uma limitação de reprodutibilidade.

Capturas reais do app devem ser produzidas em claro e escuro com a mesma versão, sem dados privados, e adicionadas ao README. Não fechar as issues funcionais somente com base em testes mock ou descrições antigas.
