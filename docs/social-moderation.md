# Moderação do Miauboxd (operador)

A fila não é uma tela administrativa no APK. Use apenas o SQL Editor do projeto miau-apps com uma conta de operador autorizada. Não compartilhe credenciais de serviço. Uma denúncia nunca implica remoção automática.

## Consultar pendências

```sql
select id, scope, target, reason, created_at
from public.miauboxd_social_reports where state=0
order by created_at limit 50;
```

Scope 0: miauboxd_social_reviews; 1: miauboxd_social_replies; 2: miauboxd_social_activity_replies; 3: miauboxd_social_activity. Consulte o alvo pelo UUID com SELECT, avalie contexto e motivo. Motivos 0 assédio/discriminação, 1 spam, 2 conteúdo impróprio, 3 spoiler, 4 outro. Não exponha identidade do denunciante. Se o alvo já foi excluído, arquive o caso.

## Registrar decisão

```sql
-- Substitua pelo UUID do relatório real; true oculta; false arquiva.
select miauboxd_private.resolve_report('UUID-DO-RELATORIO'::uuid, true);
```

Status 0 pendente, 1 ocultado, 2 arquivado. Ocultação é social, não exclui SQLite ou backups pessoais. Resenha ocultada permanece suprimida para o mesmo identificador canônico e episódio. Uma nova atividade distinta recebe novo ID e não herda a punição. Não há suspensão de conta automática. A restauração excepcional deve ser revisada manualmente por operador: para resenhas, remover também a chave correspondente de miauboxd_private.moderated_reviews antes de liberar a coluna moderated; nenhuma restauração pelo cliente.

## Limites e privacidade

20 denúncias/dia e 500 por conta, sem cópia de texto. Uma por alvo/conta. Revisar fila periodicamente e definir política de retenção na etapa 51.5. Denúncias de alvo apagado não mantêm cópia da publicação. Não usar o Miau Dev como autenticação administrativa.

Scope 4: perfil social (alvo é user_id em miauboxd_social_profiles). A decisão de ocultar restringe o perfil e a biblioteca social; não exclui a Conta Miau, backup ou biblioteca local. A flag moderated é administrada somente pelo operador. Não é suspensão permanente de autenticação.

A partir de 51.5g, ocultar perfil registra também o UUID em miauboxd_private.moderated_accounts, sem texto nem dados adicionais. Excluir/recriar o perfil não contorna a decisão. A exclusão da Conta Miau remove esse registro. Para revisão excepcional, o operador deve retirar o registro de moderação e liberar a flag do perfil na mesma transação; nunca conceder essa operação ao cliente.
