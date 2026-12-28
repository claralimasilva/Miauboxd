# Obras similares (candidato)

Filmes e séries com um único identificador TMDB compatível exibem uma gaveta
fechada abaixo de Elenco. Abrir consulta somente a primeira página do endpoint
de similaridade em pt-BR. A lista mantém a ordem da fonte, exclui a obra atual
e IDs repetidos, limita a 12 obras e abre a ficha pela identidade do catálogo.
A fonte pode sugerir obras que compartilham gêneros ou palavras-chave; não é
uma previsão de gosto nem uma confirmação de que duas obras são equivalentes.

- [TMDB filmes: similar](https://developer.themoviedb.org/reference/movie-similar)
- [TMDB séries: similar](https://developer.themoviedb.org/reference/tv-series-similar)

O transporte reaproveita ApiCacheClient e o catálogo compartilhado, com os
limites e cache existentes, sem nova chave ou provedor. O servidor atual não
aceita ainda esses caminhos. A allowlist neste candidato restringe exclusivamente
`/3/movie/{id}/similar` e `/3/tv/{id}/similar`, idioma pt-BR, página 1;
o deploy hospedado deve ser revisado e autorizado separadamente. Até então,
o catálogo compartilhado pode responder com erro, que a interface exibe, sem
buscar outro provedor. A chave TMDB pessoal existente usa o fluxo normal.
Sem identificação TMDB única, nenhuma consulta é feita. Animes, jogos,
livros e quadrinhos não recebem sugestões improvisadas neste lote.

Nenhum teste usa uma chave real, rede de produção ou dados de usuário.

## Ampliação

A gaveta usa faixa horizontal de capas, mantendo duas linhas de motivo e o
link Ver mais na primeira quando cabe. Livros textuais com identificador
público conhecido consultam uma página da busca Open Library por assunto
específico ou nome de autor; o filtro local exige coincidência real dos
metadados. Não consulta fanfics, quadrinhos ou registros locais sem identificador.
Jogos usam o catálogo popular RAWG já autorizado, uma página, somente com
sobreposição de gêneros suficientemente específica; podem não retornar sugestões.
Nenhuma atribuição de recomendação oficial é feita a essas duas fontes, e nomes
de autores iguais não são prova de identidade. Não altera o proxy hospedado,
rotas, chaves ou permissões.

[Open Library Search API](https://openlibrary.org/dev/docs/api/search)


## Livros: metadados e avaliações externas

Se um livro público confirmado não tem assuntos específicos nem autor, a
gaveta consulta uma vez os detalhes pelo ID existente. Usa os assuntos/autor
retornados apenas na comparação e nos motivos exibidos, sem alterar o livro
salvo. Fanfic, quadrinhos, IDs contraditórios ou registros sem identidade
pública continuam excluídos.

Avaliações de livros usam a nota e quantidade de leitores retornadas pela
[Open Library (obra)](https://openlibrary.org/dev/docs/api/books#ratings-and-bookshelves)
e pelo [Google Books (edição)](https://developers.google.com/books/docs/v1/reference/volumes).
Uma pesquisa ISBN somente aceita um volume inequívoco e completo. Não agrega
notas de edições, não classifica notas de leitores como crítica especializada,
não copia resenhas. Se não houver notas confiáveis, mantém apenas a fonte
confirmada ou o estado sem avaliações. Sem API autorizada de crítica
profissional, essa seção continua sem dados. Goodreads deixou de emitir
novas chaves; não há scraping nem novas credenciais. As consultas são
pontuais, com cache, usando o transporte existente e os limites da fonte.
