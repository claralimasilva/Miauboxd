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
