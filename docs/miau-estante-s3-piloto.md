# Miau Estante — piloto privado de envio de EPUB ao Kindle

Status: piloto em rascunho. A integração fica desligada; este código não cria recursos, não aplica migração e não altera o backup da Conta Miau.

- O envio assinado de um EPUB sintético já passou em um preview da Vercel: credencial temporária, S3 privado, retorno autorizado somente à origem web oficial, leitura por versão e limpeza. Isso confirma o caminho de armazenamento, não a interface ou o recebimento no Kindle.
- Antes de tornar visível o botão de nuvem, ainda faltam vincular o serviço autorizado, verificar isolamento de contas e testar Android, web e Kindle. O Miau Estante mantém a recepção de nuvem desativada até validar o transporte HTTPS no aparelho. Nenhum livro real foi enviado.

## Experiência

- Anexar um EPUB continua local (Android e web); a nuvem com seta junto de **Ler ebook** é uma ação separada de envio. O arquivo nunca entra no backup comum. Confirmar a publicação no catálogo somente depois de verificação bem-sucedida.
- O Kindle se vincula pelo Miau Estante, com aprovação pela Conta Miau no Miauboxd. A credencial do aparelho é revogável e permite apenas listar e baixar os EPUBs do próprio titular. Não pedir a senha da Conta Miau no Kindle.
- Depois de baixar, reabrir a cópia local offline. Remover da nuvem não apaga a cópia local ou o andamento. Avise que revogar um aparelho impede novos downloads, não recupera arquivos já baixados. Sincronização de posição é separada da transferência e não deve ser presumida nem ativada por esta implantação.

## Infraestrutura, apenas após aprovação

1. Usar um bucket S3 dedicado ao Miau Estante, nunca o do casamento, mesmo que a conta AWS seja a mesma. Ativar Block Public Access em todos os níveis aplicáveis, Object Ownership Bucket owner enforced, criptografia padrão e somente HTTPS. Não habilitar site estático ou CDN pública. Testar com um staging separado antes do piloto.
2. Usar o SDK oficial para assinar uploads/downloads. Dar ao papel de runtime acesso apenas aos prefixos necessários do bucket dedicado. Negar acesso por outros ambientes e a todos os buckets antigos. Se o assinador rodar na Vercel, preferir OIDC com emissor, audiência e subject exatos do projeto e ambiente, sem segredo AWS permanente; se rodar em outro servidor, documentar a origem exata do papel e o escopo antes de ativar. Nunca expor credenciais no Flutter, HTML, KOReader, repositório ou logs.
3. Configurar CORS somente para origens web Miauboxd explicitamente autorizadas e métodos/cabeçalhos exigidos pelo SDK. UPLOAD direto para staging com política POST limitada a chave, tamanho, tipo e prazo; não liberar leitura de staging. Concluir publicação somente após validação do objeto. Separar objetos publicados de uploads temporários para que links de upload antigos não consigam sobrescrever o livro pronto. Em caso de cópia de staging, condicionar a versão/ETag observada; ETag não é comprovação de integridade do EPUB.
4. Configurar expiração apenas para prefixos de objetos temporários. Verificar que nunca afeta objetos publicados; se versionamento for usado, documentar expiração de versões temporárias e exclusão efetiva. Planejar reconciliação de objetos publicados não referenciados antes de habilitar. Não mover, copiar ou ler conteúdo do casamento.
5. Manter os metadados separados dos endpoints de perfil, backup, amigos e feed. O servidor sempre deriva o titular da sessão; nunca aceita o titular do corpo da requisição. Limitar armazenamento, tamanho por arquivo, tentativas de pareamento e emissão de links de download; reservar cota atomicamente antes de assinar o upload e contabilizar o piloto por titular. Alertas do orçamento da AWS servem para aviso, não substituem limites da aplicação.
6. Em caso de rollback, fechar novos uploads e pareamentos, mas manter exclusão/revogação disponível pelo administrador autorizado. Não apagar arquivos automaticamente para economizar.

## Critérios antes de liberar

- Teste com dois titulares e dois dispositivos: nenhum vê, baixa ou remove objeto alheio; um dispositivo revogado não ganha novos links; URL assinada expira e respostas autorizadas não são cacheadas publicamente.
- Android e web iniciam apenas por ação na nuvem; anexar/ler continua funcionando sem rede. Testar erro, retry seguro sem envio duplicado, cancelamento e remoção sem perder o anexo.
- KOReader no Kindle: parear, ver título, baixar EPUB fictício com um toque e reabrir sem Wi-Fi. Nenhum teste usa livros ou senhas da Clara.
- Teste real controlado valida CORS, limite de tamanho no S3, reserva, objeto em staging, expiração, remoção e download assinado. Mocks não cobrem IAM ou CORS.
- Sem credenciais ou custos em produção até aprovação da configuração AWS/Supabase. Evitar mais de um lote de CI quando Android e web forem validados juntos.

Referências: [S3 Block Public Access](https://docs.aws.amazon.com/AmazonS3/latest/userguide/access-control-block-public-access.html), [envio e download pré-assinados](https://docs.aws.amazon.com/AmazonS3/latest/userguide/using-presigned-url.html), [OIDC da Vercel para AWS](https://vercel.com/docs/oidc/aws).
