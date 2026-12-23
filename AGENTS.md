# Instruções para agentes no Miauboxd

App Flutter para Android e Web (PWA), com dados locais e Conta Miau opcional.
Aqui está só o que é específico deste repositório. Regras comuns e o motivo de
cada uma:
[Padrões técnicos do Miau SDK](https://github.com/claralimasilva/miau-sdk/blob/main/docs/padroes-tecnicos.md)
(leia só a seção do assunto) e
[checklist dos Miau Apps](https://github.com/claralimasilva/miau-sdk/blob/main/docs/padrao-novos-apps.md).

## Nunca quebre

- **Atualização por cima:** pacote `com.clara.miauboxd`, a mesma chave de
  assinatura e `versionCode` sempre maior. Sem isso, a pessoa precisa
  desinstalar e perde os dados locais.
- **Atualizador interno:** `miauboxd.apk`, `miauboxd.apk.sha256` e
  `version.json` com os mesmos nomes e formato. Os APKs instalados dependem deles.
- **Dados da pessoa:** a biblioteca fica em `miauboxd.db` e o cache descartável
  em `miauboxd-cache.db`. Não misture os dois. Migração só apaga o dado antigo
  depois de reler e conferir o novo.
- **APKs antigos na mesma conta:** eles leem e gravam o mesmo backup. Só
  acrescente campos; não renomeie, não remova nem mude o tipo. Campo ausente
  não é exclusão.
- **Privacidade:** nota ou resenha privada, credencial e dado de conta não entram
  em cache compartilhado, log, card ou teste. Use só dados fictícios.

## Testar

O CI usa Flutter 3.50.3 e Java 21. Rode só os testes do que mudou:

```sh
flutter pub get
flutter test test/arquivo_test.dart
dart format lib test
flutter analyze
python3 -m unittest discover -s scripts -p 'test_*.py'  # workflows e scripts
node --test test/pwa_update_test.js                     # service worker
```

- `git config core.hooksPath .githooks`, uma vez por clone, formata no commit.
- O `flutter pub get` altera `analysis_options.yaml` e cria `pubspec.lock`.
  **Não inclua nenhum dos dois no commit.** Confira `git status` antes.
- `android/` é gerado por `scripts/bootstrap-android.sh`. Edite `android-res/` e
  o script, não a pasta gerada.
- Botões lado a lado: `MiauSpacing.buttonGap`. Teste em 320 dp com texto em 2x.
- Teste simulado não é teste em aparelho. Diga o que não foi verificado.

## Publicar

- **Cada merge na `main` publica um APK e a versão Web.** A exceção do APK é
  mudança só em `docs/` ou arquivos `.md`. Só mescle com autorização.
- Use **merge commit**: squash e rebase fazem a publicação repetir todos os testes.
- Em merges seguidos, saem o primeiro e o último APK. Execuções canceladas no
  meio são esperadas.
- As notas da versão são as linhas `- ` novas do `CHANGELOG.md`. Inclua-as no
  mesmo PR da mudança, em linguagem de quem usa o app.
- As funções em `supabase/functions` e os arquivos em `supabase/sql` **não** saem
  com o merge: são publicados à parte, com autorização. O app precisa funcionar
  com a versão antiga e com a nova da função.

Detalhes em [CI e publicação](docs/ci.md) e [arquitetura](docs/architecture.md).
