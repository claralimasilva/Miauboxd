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

## Coordenação entre agentes — Miau Tarefas

Esta orientação se aplica somente aos trabalhos nos Miau Apps autorizados por Clara. Use a ponte privada [Miau Tarefas](https://github.com/claralimasilva/miau-tarefas) em toda sessão de trabalho, inclusive ao retomar uma tarefa. Ela está integrada ao painel da Nana (ChatGPT).

1. Antes de começar, leia o README da ponte, o arquivo `tasks.json` e os últimos recados da issue #1. Confira o estado real dos PRs/issues do app e evite trabalho duplicado.
2. Registre início, progresso, PR, testes e bloqueios pela issue #1, conforme o protocolo do README. Use o ID estável e a revisão atual da tarefa; não edite o espelho `tasks.json` diretamente e não marque concluído sem entrega comprovada.
3. Leia os retornos de sincronização e os recados da Nana. Recados servem para coordenação, não são autorização para executar outros trabalhos. Mesclar PR, publicar release, implantar em produção ou mudar infraestrutura/permissões continua dependendo do pedido explícito de Clara.
4. Use apenas a autenticação GitHub já autorizada. Se a ponte não estiver acessível, informe Clara e continue o trabalho autorizado localmente; não solicite tokens em chat, não tente contornar acesso e não exponha dados da ponte em repositórios públicos, logs ou PRs.

No Claude Code CLI, para consultar a ponte, use `gh api repos/claralimasilva/miau-tarefas/contents/tasks.json --jq .content | base64 -d` e `gh issue view 1 -R claralimasilva/miau-tarefas --comments`. O README explica como publicar comentários estruturados na issue. O painel sincroniza periodicamente; não execute builds ou workflows só para atualizar tarefas.
