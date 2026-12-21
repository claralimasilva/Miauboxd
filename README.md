# Miauboxd

![Logo Miauboxd](assets/logo.png)

Organize séries, filmes, animes e jogos em um só lugar, com a identidade visual da família Miau. Aplicativo Android e versão web em desenvolvimento, com Flutter.

**Desenvolvido por: Clara Cavalcante**

## Instalação

1. Abra as [releases do Miauboxd](https://github.com/claralimasilva/Miauboxd/releases/latest).
2. Baixe o arquivo `miauboxd.apk` da versão mais recente.
3. Abra o APK e autorize a instalação dessa fonte no Android, se solicitado.
4. Nas próximas versões, use Ajustes → Verificar atualizações. Preserve a assinatura original para atualizar sem desinstalar.

O arquivo `miauboxd.apk.sha256` permite verificar a integridade do download. O atualizador Android consulta `version.json` no [GitHub Pages](https://claralimasilva.github.io/Miauboxd/version.json) e no [asset da release estável](https://github.com/claralimasilva/Miauboxd/releases/latest/download/version.json), sem token ou API REST pública. O APK é validado por SHA-256 e assinatura antes de abrir o instalador. Consulte [CI e publicação](docs/ci.md) para ativar Pages. Se a versão instalada ainda usar a API antiga, baixe o primeiro APK com o novo atualizador manualmente, sem desinstalar.

### Versão web (Batch 54)

Após a publicação, acesse [Miauboxd Web](https://claralimasilva.github.io/Miauboxd/) no navegador. O layout adapta a navegação e as grades ao celular, tablet ou computador. No Safari do iPhone/iPad, use Compartilhar → Adicionar à Tela de Início; em navegadores compatíveis, utilize a opção de instalação do site. Não é necessário baixar um APK no iPhone ou computador.

A versão web utiliza armazenamento do navegador; preserve backups e evite limpar dados do site. Widgets e alarmes nativos do Android não são equivalentes no navegador. Web Push, login Google web, catálogo compartilhado e compatibilidade completa de integrações dependem de configuração e validação adicionais. Consulte [Batch 54](docs/batch-54-web-pwa.md) para o status.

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
- Conta Miau opcional no welcome, login, cadastro e recuperação por código.
- Perfil social opcional: busca por nome ou @username, seguidores, solicitações, bloqueios e atividades de amigos no Descobrir.
- Avaliações de obras e episódios com visibilidade individual, médias comunitárias, curtidas, respostas, menções, notificações internas e denúncias.

### Miau Estante no KOReader

O [Miau Estante](https://github.com/claralimasilva/miau-estante.koplugin) é um plugin para organizar e abrir seus ebooks locais no KOReader. Está disponível no Storefront. O envio opcional de EPUBs pelo Miauboxd para o Kindle está em piloto privado e ainda não está disponível na versão estável. Ele é separado do backup da Conta Miau e da sincronização de posição de leitura.

O **Miau Estante Pocket** para Xteink X4 Pro (CrossPoint) é uma frente separada; a demonstração não recebe ebooks da Conta Miau. Veja [o plano de envio e de validação por aparelho](docs/miau-estante-s3-piloto.md).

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

A autenticação é opcional, disponível no welcome e em Perfil → Ajustes → Conta Miau. Ao entrar pela primeira vez, o aplicativo tenta criar uma cópia privada da biblioteca local quando não existe backup. Se já houver uma cópia diferente, preserve ambas e use Mesclar dispositivos. Em Sair da Conta Miau, o backup é confirmado antes de limpar a biblioteca local; se houver conflito, resolva-o primeiro. O próximo login em uma biblioteca vazia restaura a cópia da conta automaticamente. As credenciais de catálogo, Steam, PlayStation e IGDB são limpas localmente e restauradas da conta ao entrar novamente; o tema permanece no aparelho. O backup automático depende de ativação e funciona quando o app está aberto. Conflitos podem ser resolvidos por registro. A exclusão integral da Conta Miau remove os backups de todos os aplicativos vinculados; a exclusão de um backup isolado não apaga a conta. Chaves e autorizações das integrações são guardadas separadamente, com acesso restrito à Conta Miau, e restauradas pelo armazenamento seguro do aplicativo. Não inclui a senha ou sessão da Conta Miau; tokens revogados ou expirados podem exigir reconexão. Valide a sincronização entre aparelhos antes de depender exclusivamente da nuvem.

## Perfil social e privacidade

No Perfil, crie um @username e escolha o que compartilhar. O perfil começa privado e o compartilhamento é desativado por padrão. A busca por pessoas fica no Perfil e no final de Descobrir; perfis privados exigem aprovação para acesso à biblioteca compartilhada. Avaliações de obras e episódios têm visibilidade pública por padrão, sempre subordinada às permissões do perfil. Marque Privada para manter nota, texto e emoção apenas na biblioteca e no backup pessoal. A retirada de conteúdo já publicado é solicitada ao salvar; se estiver offline, depende da próxima sincronização bem-sucedida.

O backup pessoal nunca é usado como fonte direta de consulta social. O servidor recebe uma projeção compacta, sem credenciais, histórico completo ou imagens. As notificações sociais são internas e opcionais; atividades e notificações têm retenção de 30 dias. Respostas em conversas não são mensagens privadas. Denúncias são analisadas pela administração.

Consulte [recuperação da Conta Miau](docs/miau-auth-recovery.md), [moderação](docs/social-moderation.md) e [retenção](docs/social-retention.md).

## Importação de outros serviços

Em Perfil → Ajustes → Importar e exportar, importe o ZIP oficial do Letterboxd sem descompactar (filmes vistos, watchlist, diário, notas e resenhas), CSV, Trakt JSON ou MyAnimeList XML. O ZIP não importa dados excluídos, tags ou listas personalizadas; apenas a última resenha por filme é mantida. Revise a prévia e a política de conflitos antes de confirmar.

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

UIcons Regular Rounded por [Flaticon](https://www.flaticon.com/uicons), conforme os [termos de licença](https://www.flaticon.com/uicons/get-started). Tipografia [Quicksand](assets/fonts/Quicksand-OFL.txt) e [Nunito](assets/fonts/Nunito-OFL.txt), sob SIL Open Font License. Licenças dos componentes Flutter podem ser consultadas em Ajustes → Sobre e manutenção → Licenças de código aberto.

Metadados fornecidos por OMDb, TMDB, TVmaze, Jikan, AniList, RAWG e IGDB; dados pessoais de jogos pelas integrações Steam e PlayStation. O Miauboxd não é afiliado a esses serviços. Este produto utiliza a API TMDB, mas não é endossado nem certificado pelo TMDB.

O CI gera um relatório das dependências efetivamente resolvidas, incluindo avisos conhecidos da base OSV e arquivos de licença encontrados. Consulte [a auditoria de dependências](docs/ci.md). Avisos automatizados não equivalem a certificação de segurança ou revisão jurídica.

## Estado da auditoria

Consulte [Batch 50 — checklist e evidências](docs/batch-50-checklist.md). As imagens existentes representam versões anteriores e não são capturas novas desta auditoria. A implementação social está documentada na [checklist do Batch 51](docs/batch-51-checklist.md). A confirmação real de e-mails, a integração REST com contas reais e a validação visual Android ficam na [checklist pós-merge](docs/batch-51-post-merge.md). O backup da Conta Miau permanece privado.
