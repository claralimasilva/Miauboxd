# Miauboxd

![Logo Miauboxd](assets/logo.png)

Organize séries, filmes, animes e jogos em um só lugar, com a identidade visual da família Miau. Aplicativo Android desenvolvido em Flutter.

**Desenvolvido por: Clara Cavalcante**

## Instalação

1. Abra as [releases do Miauboxd](https://github.com/claralimasilva/Miauboxd/releases/latest).
2. Baixe o arquivo `miauboxd.apk` da versão mais recente.
3. Abra o APK e autorize a instalação dessa fonte no Android, se solicitado.
4. Nas próximas versões, use Ajustes → Verificar atualizações. Preserve a assinatura original para atualizar sem desinstalar.

O arquivo `miauboxd.apk.sha256` permite verificar a integridade do download. O atualizador Android consulta `version.json` no [GitHub Pages](https://claralimasilva.github.io/Miauboxd/version.json) e no [asset da release estável](https://github.com/claralimasilva/Miauboxd/releases/latest/download/version.json), sem token ou API REST pública. O APK é validado por SHA-256 e assinatura antes de abrir o instalador. Consulte [CI e publicação](docs/ci.md) para ativar Pages. Se a versão instalada ainda usar a API antiga, baixe o primeiro APK com o novo atualizador manualmente, sem desinstalar.

## Funcionalidades

- Início: acompanhamento de obras, próximos episódios, progresso, favoritos e lançamentos.
- Descobrir: pesquisa online, populares por categoria e cadastro personalizado.
- Lista e Diário: filtros por categoria e plataforma, histórico, avaliações de meia estrela, resenhas e estatísticas.
- Séries e animes: temporadas, sinopses, marcação de episódios e seis reações ilustradas.
- Jogos: importação Steam e PlayStation, horas, conquistas e troféus quando disponíveis; registros separados por plataforma.
- Cards compartilháveis, tema claro/escuro/sistema, backup e restauração, atualização pelo aplicativo.
- Calendário, notificações de lançamentos e lembretes personalizados por obra, sujeitos à disponibilidade dos dados e às permissões Android.
- Widgets Android de episódios, lançamentos, progresso e conquistas.
- Perfil local compartilhável, modo de alto contraste e suporte a texto ampliado.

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

| Tema | Modo claro | Modo escuro |
| :--- | :---: | :---: |
| Original | <img src="docs/screenshots/inicio-light.png" width="240" alt="Tema original claro"> | <img src="docs/screenshots/inicio-dark.png" width="240" alt="Tema original escuro"> |
| Neutro | <img src="docs/screenshots/inicio-light-neutral.png" width="240" alt="Tema neutro claro"> | <img src="docs/screenshots/inicio-dark-neutral.png" width="240" alt="Tema neutro escuro"> |

## Conta Miau e backup

Em Ajustes → Conta e backup, a autenticação é opcional. O backup automático exige uma primeira sincronização manual e funciona quando o app está aberto. Conflitos podem ser resolvidos por registro. A exclusão integral da Conta Miau remove os backups de todos os aplicativos vinculados; a exclusão de um backup isolado não apaga a conta. Credenciais das integrações externas não são enviadas. Valide a sincronização entre aparelhos antes de depender exclusivamente da nuvem.

## Importação de outros serviços

Em Ajustes → Conta e backup, importe o ZIP oficial do Letterboxd sem descompactar (filmes vistos, watchlist, diário, notas e resenhas), CSV, Trakt JSON ou MyAnimeList XML. O ZIP não importa dados excluídos, tags ou listas personalizadas; apenas a última resenha por filme é mantida. Revise a prévia e a política de conflitos antes de confirmar.

## Arquitetura

Consulte [a organização dos módulos e contratos de dados](docs/architecture.md).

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

Os PRs passam por formatação, análise estática e testes com cobertura. Alterações nativas ou de dependências também acionam compilação APK debug e conferência do áudio de notificação, sem credenciais de release. A main publica APK assinado, checksum e manifesto após as validações do workflow de release. Consulte [CI e publicação](docs/ci.md) e [novidades](CHANGELOG.md).

## Créditos e fontes

UIcons Regular Rounded por [Flaticon](https://www.flaticon.com/uicons), conforme os [termos de licença](https://www.flaticon.com/uicons/get-started). Tipografia [Fredoka](assets/fonts/Fredoka-OFL.txt) e [Nunito](assets/fonts/Nunito-OFL.txt), sob SIL Open Font License. Licenças dos componentes Flutter podem ser consultadas em Ajustes → Sobre e manutenção → Licenças de código aberto.

Metadados fornecidos por OMDb, TMDB, TVmaze, Jikan, AniList, RAWG e IGDB; dados pessoais de jogos pelas integrações Steam e PlayStation. O Miauboxd não é afiliado a esses serviços. Este produto utiliza a API TMDB, mas não é endossado nem certificado pelo TMDB.

O CI gera um relatório das dependências efetivamente resolvidas, incluindo avisos conhecidos da base OSV e arquivos de licença encontrados. Consulte [a auditoria de dependências](docs/ci.md). Avisos automatizados não equivalem a certificação de segurança ou revisão jurídica.

## Estado da auditoria

Consulte [Batch 50 — checklist e evidências](docs/batch-50-checklist.md). As imagens existentes representam versões anteriores e não são capturas novas desta auditoria. A camada social é planejada separadamente; o backup da Conta Miau permanece privado.
