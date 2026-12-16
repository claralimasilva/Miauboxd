# Batch 51 — validação pós-merge no celular

A implementação e os testes automatizados pertencem ao PR #104. Os testes abaixo exigem uma instalação real e caixas de entrada controladas pela mantenedora; não são considerados aprovados antecipadamente.

## Conta Miau
- [ ] Atualizar o APK sem desinstalar; confirmar que a biblioteca local permanece.
- [ ] Abrir o novo welcome (também reabrível em Ajustes → Sobre e manutenção) e verificar temas, login, cadastro e recuperação.
- [ ] Criar conta de teste, confirmar e-mail e login. Conferir remetente e caixa de spam.
- [ ] Recuperar senha por código, entrar com a nova senha; confirmar que a antiga e o código usado são rejeitados.
- [ ] Verificar primeiro backup, restauração e mesclagem de uma biblioteca divergente. Não sobrescrever a conta principal para testar.
- [ ] Testar offline e retorno da conexão. Não compartilhar senhas, tokens ou códigos nas issues.

## Duas contas de teste
- [ ] Buscar por nome e @username, seguir perfil público, solicitar perfil privado, aceitar e bloquear.
- [ ] Ver atividades no Descobrir, revelar spoiler e abrir feed; validar REST de autores embutidos.
- [ ] Publicar avaliação, curtir, responder, mencionar, receber notificação e denunciar.
- [ ] Alterar avaliação para privada; conferir que desaparece da outra conta e da média, inclusive após reconectar.
- [ ] Confirmar que bloquear e desativar compartilhamento revogam acesso. Validar troca de conta sem publicação indevida.
- [ ] Conferir temas, responsividade, APK e instalação/atualização.

## Operação
- [ ] Conferir primeira execução programada de miauboxd-social-retention-daily no Supabase Cron.
- [ ] Consultar Auth Logs após os dois envios de teste, sem registrar dados pessoais.
- [ ] Excluir as contas de teste quando terminar.
- [ ] Avaliar o aviso preexistente de proteção contra senhas vazadas do Supabase, sem alterar configurações compartilhadas sem avaliação.

Benchmarks dedicados dispensados por decisão da mantenedora. Falhas funcionais encontradas devem ser registradas e corrigidas, não tratadas como validadas.

- [ ] Sair da Conta Miau após alterar a biblioteca; verificar backup, welcome, biblioteca vazia, widgets e remoção das conexões pessoais. Entrar de novo e conferir restauração. Testar conflito e falha de rede: nenhuma limpeza antes de confirmar o backup.

- [ ] Configurar as integrações de teste, enviar backup, sair e verificar que todas as chaves foram removidas localmente. Entrar e conferir restauração das chaves/autorizações válidas. Testar troca de conta e conflito sem divulgar segredos.
