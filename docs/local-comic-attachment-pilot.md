# Capítulos locais de quadrinhos

Na ficha de uma obra salva em **Quadrinhos**, use **Importar ZIP ou CBZ**.
Depois da validação, escolha **Obra completa** para ler o arquivo como uma
única unidade ou **Separar em capítulos** para revisar as divisões.
Pastas distintas e nomes explícitos como `chapter2-page10.png` podem sugerir
inícios; arquivos planos numerados apenas são páginas, não capítulos. Ajuste
os nomes e páginas iniciais, veja as prévias e confirme. Nenhuma divisão fica
salva antes de confirmar; todas são gravadas em uma única transação. Conflito
com nome existente cancela toda a importação sem substituir arquivos. **Ler capítulos** reabre o
capítulo no mesmo dispositivo e retoma a última página ou posição de rolagem.
O menu do capítulo permite substituir o arquivo após confirmação. A substituição
bem-sucedida começa com uma nova posição de leitura.

O importador de #248 valida todo o arquivo antes de salvar. A importação mantém
os limites globais de 48 MiB compactados, 64 MiB expandidos, 256 páginas e 256
milhões de pixels. O adaptador rejeita capítulos acima de 250 páginas,
preservando os limites de tamanho e dimensões
do importador e a ordenação natural. O arquivo escolhido fica na origem.

O banco privado `miauboxd_comic_local.db` usa o mesmo caminho de armazenamento
dos anexos EPUB, com arquivo SQLite próprio. No Android, fica em `no_backup`.
Cada manifesto pertence ao proprietário da biblioteca, ao ID e à encarnação da
obra, à edição e ao capítulo local. Para um registro legado, o primeiro uso
atribui uma identidade local à linha persistida. Cada substituição recebe um
novo token. Manifesto e páginas são gravados em uma única transação.

A reabertura consulta os metadados e carrega os bytes das páginas conforme a
janela do leitor. Cada página fica em partes de até 128 KiB para respeitar o
CursorWindow do Android. O leitor invalida a janela em memória quando muda a
conta, a obra, a edição ou o token do anexo. Uma nova encarnação da obra começa
com a lista de capítulos vazia. As páginas ficam no banco privado do aparelho.
A conclusão no leitor é um estado da tela. O marcador local grava apenas a
posição do anexo.

## Teste em aparelho

1. No Android, parta de uma instalação com biblioteca existente. Abra uma
   ficha de Quadrinhos, cancele o seletor, depois importe um CBZ sintético
   com páginas 2 e 10. Confira a ordem, zoom e rolagem.
2. Feche o app, reabra a ficha e confirme a retomada da página. Substitua o
   arquivo e confirme que a leitura começa na primeira página.
3. Troque de conta e volte à ficha. Exclua e recrie a mesma obra e confira que
   ela começa sem o capítulo antigo. Repita no PWA para validar o seletor e a
   persistência do SQLite no navegador.
