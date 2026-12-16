# Batch 52.6 — Retorno web e validação antes da publicação

## Estado real
O repositório ainda não contém uma distribuição web funcional do Miauboxd. A aplicação usa APIs nativas, armazenamento SQLite e integrações Android. Esta etapa não é um port completo para PWA.

O adaptador condicional miau_oauth_browser usa navegação na própria aba, verifica o callback HTTPS e remove o código da URL antes da troca. O painel de conta recupera a tentativa com state e PKCE armazenados. A UI web permanece desativada sem MIAU_OAUTH_WEB_ENABLED, além de MIAU_OAUTH_ENABLED, MIAU_OAUTH_CLIENT_ID e MIAU_OAUTH_REDIRECT. Não incluir segredos nessas variáveis.

## Aceitação do port web
- Implementar armazenamento local e backup compatíveis com web e origem HTTPS própria; evitar compartilhamento de armazenamento entre páginas de projetos.
- Garantir rota de callback que serve a SPA e inicialização do painel de conta após retorno, inclusive se onboarding já concluído. Não publicar flag antes de teste de refresh, restauração e navegação.
- Validar isolamento entre abas, cancelamento, retorno duplicado, state divergente, expiração e logout durante troca. Não armazenar/verbalizar tokens em logs ou analytics.
- Testar Chrome/Firefox/Safari iOS, PWA e navegação offline. O teste Dart VM verifica somente correspondência da URL e stub; não equivale a teste de browser.
- Definir callback exato e cliente público distinto quando necessário para cada plataforma. Android App Links exige assetlinks.json e SHA-256 do certificado de assinatura de release.

## Segurança: bloqueios de produção
1. Hospedar portal em origem HTTPS dedicada; usar dependência JS verificada por integridade/lockfile. Configurar Site URL/Authorization Path sem quebrar links atuais.
2. Criar cliente público do Miauboxd, registrar redirect HTTPS exato; manter registro dinâmico desabilitado.
3. Validar baseline e regras por client_id em staging, com matriz de acesso entre dois usuários, dois apps e cliente desconhecido. Reavaliar RPC SECURITY DEFINER, Edge Functions, Realtime e Storage. Não executar baseline diretamente em produção: ele bloqueia todos os clientes OAuth enquanto não houver regras finais.
4. Testar Google, e-mail/senha, OTP, conta existente, refresh, backup/credenciais, logout e revogação. Tokens já emitidos podem continuar válidos até expirar; rotas sensíveis precisam verificar sessão quando apropriado.
5. Só depois habilitar OAuth Server e flags de release. Preservar método tradicional e plano de rollback.

Google habilitado segundo confirmação da proprietária. O acesso ao painel Auth, a origem definitiva, o client_id e a assinatura Android não foram configurados pelo agente. As etapas acima não estão concluídas por esta alteração.
