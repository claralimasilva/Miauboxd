# Miau Estante: piloto privado de envio de EPUB a e-readers

Status: piloto em rascunho. A integração fica desligada; este código não cria recursos, não aplica migração e não altera o backup da Conta Miau.

- O envio assinado de um EPUB sintético já passou em um preview da Vercel: credencial temporária, S3 privado, retorno autorizado somente à origem web oficial, leitura por versão e limpeza. Isso confirma o caminho de armazenamento, não a interface ou o recebimento no Kindle.
- Antes de tornar visível o botão de nuvem, ainda faltam vincular o serviço autorizado, verificar isolamento de contas e testar Android, web e Kindle. O Miau Estante mantém a recepção de nuvem desativada até validar o transporte HTTPS no aparelho. Nenhum livro real foi enviado.

## Experiência

- Anexar um EPUB continua local (Android e web); a nuvem com seta junto de **Ler ebook** é uma ação separada de envio. O arquivo nunca entra no backup comum. Confirmar a publicação no catálogo somente depois de verificação bem-sucedida.
- A aprovação do código exibido no e-reader acontece no Miauboxd, pela Conta Miau. A credencial do aparelho é revogável e permite apenas listar e baixar os EPUBs do próprio titular. O e-reader nunca recebe a senha nem a sessão da Conta Miau.
- Depois de baixar, reabrir a cópia local offline. Remover da nuvem não apaga a cópia local ou o andamento. Avise que revogar um aparelho impede novos downloads, não recupera arquivos já baixados. Sincronização de posição é separada da transferência e não deve ser presumida nem ativada por esta implantação.

## Duas frentes, uma biblioteca

A configuração de teste só da Conta Miau não expõe pareamento ou downloads de e-readers. Um teste controlado de upload no app não autoriza ligar nenhuma frente de e-reader.

O Miauboxd é responsável por consentimento de envio, catálogo privado, vinculação/revogação, validação dos EPUBs e armazenamento. A mesma Conta Miau e o mesmo bucket privado mantêm **uma cópia por vínculo**, sem duplicar o EPUB para cada tipo de aparelho. Cada aparelho tem sua própria sessão revogável. Os adaptadores dos leitores e seus testes/lançamentos não fazem parte de um mesmo release.

| Frente | Contrato e situação | Condição para teste com nuvem |
| --- | --- | --- |
| Kindle / Miau Estante para KOReader | Mantém o contrato JSON atual: código de vinculação, catálogo paginado por cursor e download sob demanda. O plugin do Storefront continua local. | Confirmar HTTPS no Kindle físico, depois testar vinculação, catálogo, download e reabertura offline de um EPUB fictício em preview isolado. |
| Xteink X4 Pro / Miau Estante Pocket | CrossPoint usa catálogo nativo com `device_code` e paginação por `offset`/`limit`. A demonstração não usa a Conta Miau. | Não conectar ao catálogo privado no CrossPoint 2.0.0: [catálogo/pareamento](https://github.com/crosspoint-reader/crosspoint-reader/blob/2.0.0/src/util/PluginHttp.cpp#L19-L30) e [download](https://github.com/crosspoint-reader/crosspoint-reader/blob/2.0.0/src/network/HttpDownloader.cpp#L21-L33) não validam o certificado. Exigir firmware que valide certificado e nome do servidor no aparelho, nos dois caminhos. |

A futura tradução para CrossPoint deve ter entrada e política de habilitação próprias, sobre as mesmas regras de titularidade do catálogo; não mudar o protocolo do Kindle. A paginação do Pocket deve ter ordenação estável e limites no servidor. Emitir links curtos somente para o EPUB escolhido; não incluir URLs assinadas nas listagens nem repassar a credencial do aparelho ao armazenamento. Nenhum adaptador deve aceitar o tipo de dispositivo alegado pelo cliente como autorização. O teste de habilitar só Kindle deve provar que chamadas do Pocket continuam indisponíveis antes de acessar Conta Miau, catálogo ou S3. O inverso também vale para futura liberação só do Pocket.

No estado deste PR, **nenhum deles é habilitado**: o app não injeta o cliente de nuvem em produção e não há endpoint publicado. A demo e o futuro Plugin Hub não alteram esse estado. Evitar publicar o protótipo como se a integração privada já funcionasse.

## Infraestrutura, apenas após aprovação

1. Usar um bucket S3 dedicado ao Miau Estante, nunca o do casamento, mesmo que a conta AWS seja a mesma. Ativar Block Public Access em todos os níveis aplicáveis, Object Ownership Bucket owner enforced, criptografia padrão e somente HTTPS. Não habilitar site estático ou CDN pública. Testar com um staging separado antes do piloto.
2. Usar o SDK oficial para assinar uploads/downloads. Dar ao papel de runtime acesso apenas aos prefixos necessários do bucket dedicado. Negar acesso por outros ambientes e a todos os buckets antigos. Se o assinador rodar na Vercel, preferir OIDC com emissor, audiência e subject exatos do projeto e ambiente, sem segredo AWS permanente; se rodar em outro servidor, documentar a origem exata do papel e o escopo antes de ativar. Nunca expor credenciais no Flutter, HTML, KOReader, repositório ou logs.
3. Configurar CORS somente para origens web Miauboxd explicitamente autorizadas e métodos/cabeçalhos exigidos pelo SDK. Upload direto por PUT condicional, com chave, tamanho, tipo e prazo assinados; não liberar leitura de staging. A mesma condição impede reuso da URL enquanto o objeto ou selo existir. Concluir publicação somente após validação do objeto. Separar objetos publicados de uploads temporários para que links de upload antigos não consigam sobrescrever o livro pronto. Em caso de cópia de staging, condicionar a versão/ETag observada; ETag não é comprovação de integridade do EPUB.
4. Não aplicar lifecycle genérico aos objetos publicados ou aos selos atuais do staging. Limpar versões exatas apenas após a reconciliação provar que a reserva expirou e que o selo bloqueia gravações atrasadas. A cota só volta depois da confirmação dos objetos temporários e prontos. Não mover, copiar ou ler conteúdo do casamento.
5. Manter os metadados separados dos endpoints de perfil, backup, amigos e feed. O servidor sempre deriva o titular da sessão; nunca aceita o titular do corpo da requisição. Limitar armazenamento, tamanho por arquivo, tentativas de pareamento e emissão de links de download; reservar cota atomicamente antes de assinar o upload e contabilizar o piloto por titular. Alertas do orçamento da AWS servem para aviso, não substituem limites da aplicação.
6. Em caso de rollback, fechar novos uploads e pareamentos, mas manter exclusão/revogação disponível pelo administrador autorizado. Não apagar arquivos automaticamente para economizar.

## Critérios antes de liberar

- Teste com dois titulares e dois dispositivos: nenhum vê, baixa ou remove objeto alheio; um dispositivo revogado não ganha novos links; URL assinada expira e respostas autorizadas não são cacheadas publicamente.
- Android e web iniciam apenas por ação na nuvem; anexar/ler continua funcionando sem rede. Testar erro, retry seguro sem envio duplicado, cancelamento e remoção sem perder o anexo.
- Cada leitor valida seu próprio fluxo e rejeita certificados inválidos e nomes divergentes para API e download. Parear, listar, baixar EPUB fictício e reabrir sem Wi-Fi. Nenhum teste usa livros ou senhas da Clara. Um leitor não depende da aprovação ou publicação do outro.
- Teste real controlado valida CORS, limite de tamanho no S3, reserva, objeto em staging, expiração, remoção e download assinado. Mocks não cobrem IAM ou CORS.
- Sem credenciais ou custos em produção até aprovação da configuração AWS/Supabase. Evitar mais de um lote de CI quando Android e web forem validados juntos.

Referências: [S3 Block Public Access](https://docs.aws.amazon.com/AmazonS3/latest/userguide/access-control-block-public-access.html), [envio e download pré-assinados](https://docs.aws.amazon.com/AmazonS3/latest/userguide/using-presigned-url.html), [OIDC da Vercel para AWS](https://vercel.com/docs/oidc/aws).
