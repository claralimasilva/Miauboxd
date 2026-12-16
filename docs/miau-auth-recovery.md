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

## Modelo HTML (recuperação)

Assunto: Recupere sua senha da Conta Miau

```html
<div style="background:#fff2f6;padding:28px 12px;font-family:Arial,sans-serif;color:#543747">
  <div style="max-width:440px;margin:auto;background:#fff;border:1px solid #f2d4e1;border-radius:24px;padding:28px;text-align:center">
    <div style="font-size:30px;color:#a45375">♡</div>
    <h1 style="font-size:24px;color:#a45375;margin:8px 0">Conta Miau</h1>
    <p style="font-size:14px;color:#785a69">Uma conta, todos os seus Miau Apps.</p>
    <h2 style="font-size:20px;margin-top:24px">Recuperar sua senha</h2>
    <p>Use o código abaixo no aplicativo Miau em que solicitou a recuperação.</p>
    <div style="background:#fae7f0;border-radius:16px;padding:18px;margin:22px 0;font-size:32px;font-weight:bold;letter-spacing:6px;color:#914367">{{ .Token }}</div>
    <p style="font-size:14px">O código é temporário e de uso único. Não compartilhe com ninguém.</p>
    <p style="font-size:13px;color:#785a69">Se você não solicitou a alteração, ignore este e-mail. Sua senha não será alterada.</p>
    <hr style="border:0;border-top:1px solid #f2d4e1;margin:24px 0">
    <p style="font-size:12px;color:#785a69">Miau Apps · Desenvolvido por Clara Cavalcante</p>
  </div>
</div>
```

Cole em Authentication → Emails → Reset Password (modelos). Salve e teste no app, digitando o código sem abrir link de recuperação. Se outros apps dependem do link, preserve-o separadamente; usar o link pode consumir o mesmo código. Não altere a confirmação de cadastro.

## Teste real sem instalar o APK

Em um checkout da branch batch-51-social, execute `python3 scripts/check_miau_email.py`. O script usa exclusivamente a chave pública presente no aplicativo e a API Auth, solicita um endereço novo de teste sob seu controle, duas senhas exclusivas (entrada oculta) e a confirmação do recebimento. Não registra credenciais, não solicita senha SMTP, não altera a configuração do projeto nem repete envios automaticamente. Cria uma conta de teste real que permanece disponível para validar as interações sociais; exclua-a manualmente depois. Verifique a caixa de entrada, spam, remetente e a página de confirmação. Se houver limitação de envio, aguarde o intervalo indicado pelo Supabase antes de tentar de novo. O script não substitui o teste visual no APK.
