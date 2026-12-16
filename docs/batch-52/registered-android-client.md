# Cliente Android — cadastro confirmado

Em 16/12/2026, foi verificado no Supabase miau-apps:

- client_id: 47128ba6-85fd-4eae-b1b3-fba54ce7138a (identificador público)
- client_type: public
- token_endpoint_auth_method: none
- redirect_uri: https://miau-conta.vercel.app/callback/miauboxd

Configuração de build Android (somente depois do aceite de segurança):
- MIAU_OAUTH_ENABLED=true (por padrão false)
- MIAU_OAUTH_CLIENT_ID=47128ba6-85fd-4eae-b1b3-fba54ce7138a
- MIAU_OAUTH_REDIRECT=https://miau-conta.vercel.app/callback/miauboxd
- MIAU_OAUTH_ANDROID_REDIRECT=https://miau-conta.vercel.app/callback/miauboxd (bootstrap)

A origem do portal foi confirmada no Vercel. A URL de consentimento planejada é https://miau-conta.vercel.app/oauth/. A Site URL atual do Supabase continua no GitHub Pages; não substituí-la antes de preservar os fluxos de e-mail e recuperação dos apps existentes.

Não há ativação, autorização de acesso a dados ou mudança de políticas por este cadastro. O cliente web deve ser registrado separadamente. Antes de usar: validar o certificado SHA-256 do APK publicado, servir assetlinks.json em /.well-known/assetlinks.json e testar App Links; validar regras integradas e funções Edge; verificar SDK e chave pública do portal; preservar callbacks de e-mail. Não expor segredos.
