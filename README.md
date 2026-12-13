# Miauboxd

![Logo Miauboxd](assets/logo.png)

Organize séries, filmes, animes e jogos em um só lugar, com a identidade visual da família Miau. Aplicativo Android desenvolvido em Flutter.

**Desenvolvido por: Clara Cavalcante**

## Instalação

1. Abra as [releases do Miauboxd](https://github.com/claralimasilva/Miauboxd/releases/latest).
2. Baixe o arquivo `miauboxd.apk` da versão mais recente.
3. Abra o APK e autorize a instalação dessa fonte no Android, se solicitado.
4. Nas próximas versões, use Ajustes → Verificar atualizações. Preserve a assinatura original para atualizar sem desinstalar.

O arquivo `miauboxd.apk.sha256` permite verificar a integridade do download.

## Funcionalidades

- Início: acompanhamento de obras, próximos episódios, progresso, favoritos e lançamentos.
- Descobrir: pesquisa online, populares por categoria e cadastro personalizado.
- Lista e Diário: filtros por categoria e plataforma, histórico, avaliações de meia estrela, resenhas e estatísticas.
- Séries e animes: temporadas, sinopses, marcação de episódios e seis reações ilustradas.
- Jogos: importação Steam e PlayStation, horas, conquistas e troféus quando disponíveis; registros separados por plataforma.
- Cards compartilháveis, tema claro/escuro/sistema, backup e restauração, atualização pelo aplicativo.
- Calendário e notificações de lançamentos sujeitos à disponibilidade dos dados e às permissões Android.

## Configuração das integrações

Abra Ajustes e use as seções de catálogos ou integrações correspondentes. Use suas próprias credenciais; não publique chaves ou tokens em issues, capturas ou backups compartilhados.

| Serviço | Configuração |
| --- | --- |
| OMDb | Solicite uma chave em [OMDb](https://www.omdbapi.com/apikey.aspx), confirme o cadastro quando solicitado e cole a chave no campo OMDb. |
| TMDB | Crie uma conta em [TMDB](https://www.themoviedb.org/settings/api), solicite a chave de API e cole no campo TMDB. |
| RAWG | Obtenha uma chave em [RAWG](https://rawg.io/apidocs) e informe nos Ajustes. |
| Steam | Obtenha a [Steam Web API Key](https://steamcommunity.com/dev/apikey) e o SteamID64 de 17 dígitos nos detalhes da conta. Informe ambos na integração Steam, permita acesso aos detalhes dos jogos quando necessário e sincronize. |
| PlayStation | Entre na conta Sony pelo navegador, use Obter NPSSO na Sony na integração PlayStation, copie somente o NPSSO e sincronize. Nunca forneça sua senha ao app. |
| IGDB | Habilite 2FA na Twitch, registre uma aplicação confidencial no [console Twitch](https://dev.twitch.tv/console/apps), categoria Application Integration, redirecionamento http://localhost. Informe Client ID e Client Secret no painel IGDB. |

TVmaze, Jikan e AniList complementam o catálogo sem exigir uma chave pessoal. A disponibilidade de dados, limites de requisições e cobertura variam por provedor. A integração PlayStation é experimental e não oficial; pode exigir nova autorização. IGDB fornece estimativas de duração quando disponíveis. Não são garantidos dados completos de bibliotecas privadas ou conquistas.

O app usa cache local para reduzir consultas. Utilize os controles de teste, edição e remoção de chaves nos Ajustes. As integrações dependem de acesso à internet.

## Capturas de tela

Capturas reais do aplicativo em Android, com biblioteca fictícia de demonstração:

| Modo claro | Modo escuro |
| --- | --- |
| <img src="docs/screenshots/inicio-light.png" width="280" alt="Início no modo claro"> | <img src="docs/screenshots/inicio-dark.png" width="280" alt="Início no modo escuro"> |

Geradas pelo [workflow Android screenshots](https://github.com/claralimasilva/Miauboxd/actions/runs/49130102969).

Para captura local: Com o APK instalado e o dispositivo ou emulador conectado via ADB, abra Início com uma biblioteca de demonstração sem dados pessoais, selecione o tema correspondente nos Ajustes e execute:

```sh
bash scripts/capture-screenshots.sh light inicio
# Alterne para o tema escuro e retorne ao Início antes da segunda captura.
bash scripts/capture-screenshots.sh dark inicio
```

O script salva os PNGs em `docs/screenshots/`. Revise as imagens antes de versionar e inserir no README. Não utilizamos mockups como se fossem screenshots do aplicativo.

## Desenvolvimento e testes

Utilize Flutter 3.50.3 e Java 21, conforme os workflows atuais.

```sh
bash scripts/bootstrap-android.sh
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test --coverage
flutter build apk --debug
python3 scripts/verify-notification-audio.py build/app/outputs/flutter-apk/app-debug.apk
```

Os PRs passam por verificações de formatação, análise, testes e build debug. A main publica APK assinado e checksum após suas próprias validações. Consulte [CI e publicação](docs/ci.md) e [novidades](CHANGELOG.md).

## Créditos e fontes

UIcons Regular Rounded por [Flaticon](https://www.flaticon.com/uicons), conforme os [termos de licença](https://www.flaticon.com/uicons/get-started). Tipografia Fredoka e Nunito.

Metadados fornecidos por OMDb, TMDB, TVmaze, Jikan, AniList, RAWG e IGDB; dados pessoais de jogos pelas integrações Steam e PlayStation. O Miauboxd não é afiliado a esses serviços. Este produto utiliza a API TMDB, mas não é endossado nem certificado pelo TMDB.
