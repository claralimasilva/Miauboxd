# Piloto local: importar um capítulo ZIP/CBZ e entregar ao leitor

Este candidato integra os arquivos exatos de #247 e #248 a partir de
a0f6bc03, sem alterar a interface de detalhes nem habilitar rota de produção.

- `pickLocalComicChapterSource` abre o seletor de arquivo para um ZIP/CBZ
  escolhido explicitamente (sem dados pré-carregados nem acesso por caminho).
  Exige os identificadores locais opacos de titular, obra, edição e capítulo,
  além de um predicado do contexto atual, e revalida antes/depois do seletor,
  durante o stream e após a validação. A decodificação nativa já em execução
  não é interrompida; o resultado obsoleto é descartado.
- Cada seleção aceita cria um token aleatório de 192 bits. Nem título, nem
  nome do arquivo, nem hash de conteúdo viram identidade de anexo. O token
  é efêmero: este piloto não promete recuperar a posição após reiniciar.
- As imagens validadas mantêm a ordem natural, dimensões verificadas e views
  de bytes imutáveis. O adaptador só empresta os bytes da página solicitada:
  não relê o ZIP, não infla ou decodifica outra vez. O leitor revalida
  dimensões/tipo e decodifica o próprio conjunto ativo limitado.
- O importador admite até 256 páginas; o leitor só aceita 250. O adaptador
  rejeita 251–256, sem truncar. O arquivo original é limitado a 48 MiB, os
  bytes raster codificados retidos a 64 MiB; cada página ≤12 MiB e 12 MP,
  total declarado ≤256 MP. O cache do leitor acrescenta até 24 MiB
  codificados, 48 MiB decodificados e 5 páginas, com alvo de 4 MP por
  decodificação. Buffers temporários e memória nativa do codec são adicionais;
  não confundir esses tetos de dados residentes com o pico total do processo.
- Não há criação de obra, vinculação, gravação em histórico, progresso remoto,
  S3, backup ou persistência de capítulos e marcadores. A conclusão continua
  explícita na tela isolada; não há callback de conclusão para fora do leitor.

Os testes sintéticos exercitam seleção por stream válido, ordem, identidade,
bytes imutáveis, invalidação de escopo, cancelamento, limite de páginas e
leitor real com avanço/conclusão. O seletor nativo é injetável nesses testes;
a integração física no aparelho ainda não foi feita.

Próxima etapa, separada: armazenamento local privado de anexo com identidade
estável e escrita transacional de manifesto/páginas, leitura de páginas
limitada, exclusão e substituição por token e titular, e fechamento imediato
do leitor/cache quando o contexto da conta ou a edição mudar. Só depois
integrar ao fluxo de escolha de capítulo na ficha, com armazenamento e
marcador duráveis, teste físico e rollback sem perda de dados. Não exibir um
botão funcional de importação antes disso.
