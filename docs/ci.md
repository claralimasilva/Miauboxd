# CI e publicação

Execute bash scripts/bootstrap-android.sh, flutter pub get, flutter analyze e flutter test.
Os PRs validam formatação, análise, testes e APK debug.
A main publica uma release assinada após validação, com miauboxd.apk e checksum.
Configure os quatro repository secrets ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS e ANDROID_KEY_PASSWORD com um keystore exclusivo e permanente.
Não use assinatura debug em releases. O versionamento inicial usa 1.0.N e build number N (número da execução do workflow).
O scaffold Android temporário é gerado a partir do Flutter stable; deve ser versionado e SDK fixado antes da distribuição de produção.
