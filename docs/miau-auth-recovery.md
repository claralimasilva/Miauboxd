# Recuperação da Conta Miau

O app solicita recuperação pela API Auth /recover e verifica o código com /verify (type recovery); redefine senha usando a sessão temporária sem persistir seu token. A confirmação de cadastro continua pelo e-mail existente. Não há dados pessoais em logs.

No projeto miau-apps, abra Authentication → Email Templates → Reset Password. Inclua um código no template (não apenas o link):

```html
<h2>Redefinir a senha da Conta Miau</h2>
<p>Use este código no aplicativo Miau que solicitou a recuperação:</p>
<p><strong>{{ .Token }}</strong></p>
<p>Se você não pediu a redefinição, ignore este e-mail.</p>
```

A alteração é compartilhada entre apps; preserve quaisquer instruções ou links utilizados pelos outros aplicativos. O código e o link de recuperação representam o mesmo pedido e não devem ser reutilizados. Teste com uma conta real autorizada. Não insira tokens ou segredos no repositório.
