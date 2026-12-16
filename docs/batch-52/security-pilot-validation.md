# Batch 52.7 — Segurança do piloto

Auditoria de 16/12/2026: confirmadas 17 tabelas públicas com RLS, RPCs de Miauboxd/Gymiau e três Edge Functions. O esquema Auth tem sessions.oauth_client_id, sessions.not_after e oauth_consents.revoked_at. Não há branch de staging disponível. Nenhum backup real foi consultado.

## Código preparado
- oauth-pilot-staging.sql substitui oauth-deny-baseline.sql (não executar ambos): registro privado de clientes, restrição por app_id, cliente desconhecido negado, políticas restritivas, rota RPC exata, verificação de consentimento e sessão existentes. Sem cliente habilitado por padrão.
- oauth-pilot-test.sql usa dados inteiramente sintéticos e um PostgreSQL descartável no CI. Não é teste do gateway Auth, Storage, PostgREST ou Edge real.
- edge-candidates: cópias das funções atuais delete-miau-account e miau-treino-web-push com bloqueio de tokens OAuth, após verificação do bearer pelo Auth. Não foram implantadas; revisar com os repositórios de origem antes de deploy. Gymiau-media-maintenance usa segredo de cron separado, não recebe sessão OAuth.
- Exclusão de conta exige senha no fluxo atual: uma conta criada somente via Google precisará de fluxo seguro de reautenticação próprio antes de oferecer exclusão via novo login.

## Antes da produção
1. Executar CI sintético. Criar staging separado (branch gerenciada pode ter custo; não criar sem autorização), com cópia das migrações reais, sem dados pessoais.
2. Testar claims reais de OAuth, privilégios das funções, schema exposto exclusivamente public e o formato real request.path no gateway. O hook vale apenas para Data API; verificar RLS em Storage e Realtime, permissões de schemas privados e rotas futuras.
3. Testar Edge candidates, inclusive sessão normal Google e conta criada sem senha. Não usar segredo do serviço no aplicativo.
4. Registrar cliente público real em staging, inserir ID no registro inicialmente desabilitado, validar duas identidades, dois clientes, leitura/escrita de backups e revogação. Testar APIs com tokens expirados/revogados e acesso cruzado.
5. Só então revisão do rollout e autorização de ativação, publicar portal em origem dedicada, configurar cliente de produção, aplicar regras revisadas e habilitar flags de release. Não rodar o SQL candidato diretamente em produção.

Não foi feita mudança no banco ou nas funções implantadas. Não presumir que os testes sintéticos substituem validação integrada.
