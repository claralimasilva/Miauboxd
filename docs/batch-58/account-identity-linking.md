# Conta Miau — vinculação de identidades (58.5.3)

O projeto compartilhado usa a vinculação automática nativa do Supabase Auth para identidades com o mesmo e-mail verificado. O aplicativo OAuth utiliza o identificador retornado pelo servidor (userinfo sub); não cria nem associa UUIDs com base em texto digitado no cliente.

Referência: https://supabase.com/docs/guides/auth/auth-identity-linking

## Auditoria somente leitura — 17/12/2026

Consulta agregada a auth.users e auth.identities: cinco contas com e-mail, cinco confirmadas, duas com identidade Google, uma com Google e senha simultaneamente, zero contas SSO e zero grupos de e-mail duplicados. Nenhum e-mail, hash, token ou UUID individual foi extraído ou registrado. A presença dos dois métodos no mesmo UUID comprova a vinculação armazenada; não comprova um novo login ponta a ponta em cada método.

Nenhuma alteração em auth.users, auth.identities, políticas de autenticação, usuários ou backups foi realizada. Não há duplicatas que justifiquem migração.

## Comportamento esperado

- E-mail/senha confirmado primeiro: login com Google usando o mesmo e-mail verificado deve retornar o mesmo UUID.
- Google primeiro: use recuperação por código para definir senha na conta existente, em vez de novo cadastro. O fluxo existente verifica o código com o servidor e atualiza a senha usando o token de recuperação; não altera UUID.
- E-mail diferente: não presumir que pertence à mesma pessoa.
- E-mail não verificado, conflito de provedor ou UUID distinto: não mesclar com base no e-mail informado. Exigir controle comprovado da conta.
- Se forem encontradas duplicatas reais, inventariar todas as relações e backups de todos os Miau Apps, obter prova de controle das duas contas, preparar transação idempotente e plano de reversão, revisar conflitos e testar em ambiente isolado antes de qualquer migração. Não oferecer fusão automática nem manipular identidades diretamente.

## Aceite integrado pendente

Testar em ambiente de testes ou com contas de teste autorizadas: e-mail/senha -> Google -> e-mail/senha; Google -> recuperação por código -> senha -> Google; e-mails diferentes; e-mail não confirmado; callback cancelado; recuperação inválida; retorno Web/Android. Comparar o UUID antes/depois e confirmar perfil, biblioteca e backup preservados. Não testar com senhas reais de usuários nem criar contas em produção automaticamente.

A auditoria pode ser repetida sem expor dados pessoais:

```sql
with u as (
 select id, lower(btrim(email)) as email_key,
  email_confirmed_at is not null as confirmed,
  coalesce(encrypted_password,'')<>'' as password_set,
  is_sso_user
 from auth.users where email is not null and btrim(email)<>''
), i as (
 select user_id, bool_or(provider='google') as google
 from auth.identities group by user_id
), duplicates as (
 select email_key,count(*) as n from u group by email_key having count(*)>1
)
select count(*) as accounts,
 count(*) filter(where confirmed) as confirmed_accounts,
 count(*) filter(where coalesce(i.google,false)) as google_accounts,
 count(*) filter(where password_set and coalesce(i.google,false) and confirmed)
  as confirmed_google_and_password,
 count(*) filter(where is_sso_user) as sso_accounts,
 (select count(*) from duplicates) as duplicate_email_groups
from u left join i on i.user_id=u.id;
```
