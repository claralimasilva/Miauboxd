# Confirmação por código — Conta Miau

No projeto compartilhado miau-apps, abra Authentication → Email Templates → Confirm signup.
Mantenha a confirmação de e-mail habilitada. Acrescente o código numérico ao modelo atual sem remover o link existente, para manter compatibilidade com os demais aplicativos Miau.

Exemplo de conteúdo HTML (preserve a identidade visual existente):

```html
<p>Seu código de confirmação da Conta Miau:</p>
<h2>{{ .Token }}</h2>
<p>Digite o código no aplicativo. Se preferir, <a href="{{ .ConfirmationURL }}">confirme pelo link</a>.</p>
<p>Se você não solicitou o cadastro, ignore este e-mail.</p>
```

Não modifique o modelo Reset password nem as credenciais SMTP. A confirmação pelo aplicativo cria a sessão somente após verificação pelo Supabase. Contas já confirmadas continuam usando e-mail e senha; sessões existentes não são alteradas.

## Validação

- Cadastro novo: receber código, inserir no aplicativo, confirmar e entrar.
- Código incorreto ou expirado: não criar sessão; solicitar novo código após o intervalo permitido.
- Cadastro pendente: entrar com senha e abrir confirmação quando o servidor informar email_not_confirmed.
- Link alternativo: confirmar pelo link e entrar com senha.
- Reiniciar app e validar a sessão; verificar que contas já confirmadas não recebem código.
- Testar Android e web; confirmar que os demais aplicativos continuam aceitando o link.
- Não registrar códigos, senhas ou tokens em logs.

O template é uma configuração do projeto hospedado, não uma alteração SQL; a publicação deste PR não modifica o template automaticamente.
