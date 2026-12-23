# Premiações: categorias de livros e moderação administrativa

Este documento registra o diagnóstico das categorias de livros nas Premiações da comunidade e o desenho da área administrativa de moderação de indicações.

## Por que Melhor Livro e Pior Livro não apareciam

Na verificação pública somente leitura feita em 23/12/2026:

- A função `public.miauboxd_award_current_v3` retornou HTTP 404 (`PGRST202`), confirmando que `docs/batch-60/award-books-candidate.sql` ainda não foi aplicado em produção.
- O app recorreu automaticamente a `public.miauboxd_award_current_v2`, que entregou a edição 2026 já publicada e aberta (`23/12/2026 00:00` a `30/12/2026 00:00`, horário de Brasília) com 48 indicados nas 8 categorias originais (6 por categoria em filmes, séries, animes e jogos) e sem `books_enabled`.
- No cliente Flutter, também havia ajustes necessários: `awardCatalogId` ignorava aliases de livros fora de `isbn:` guardados em `externalIds` (`openlibrary:`, `google:`, `applebooks:`), `_readOnlyEdition` descartava `booksEnabled` durante recargas, e a grade de categorias precisava acomodar cinco categorias por troféu com equilíbrio em telas estreitas e desktop.

A cédula de 2026 já aberta não é alterada automaticamente. Nenhum SQL é aplicado em produção sem autorização explícita.

## Moderação administrativa (somente servidora autorizada)

O candidato SQL em `docs/batch-71/award-moderation-candidate.sql` cria a moderação sem usar `service_role` no cliente e sem expor propostas ou votos privados a usuários comuns:

- Tabela privada `miauboxd_award_private.admins` com RLS ativa e acesso restrito a `service_role`.
- Função privada `miauboxd_award_private.is_admin()`, que exige sessão autenticada (`auth.uid()`), conta não anônima, escopo OAuth do `miauboxd` e presença na tabela de admins.
- `public.miauboxd_award_is_admin()`: devolve `boolean` apenas para `authenticated`; qualquer falha, ausência de migração (404) ou conta comum falha fechada como `false`.
- `public.miauboxd_award_pending_suggestions(p_year)`: agrupa indicações pendentes por `(year, category_key, catalog_id)` com contagem agregada, sem expor `user_id` de quem indicou nem votos individuais, e lista obras já cadastradas na edição para deduplicação.
- `public.miauboxd_award_moderate_suggestion(...)`: valida admin, bloqueia alterações quando a edição já está publicada ou com votação aberta (preservando cédula e votos), aprova ou rejeita em transação, vincula aliases de provedores diferentes a uma mesma obra canônica quando solicitado e recusa conflitos de alias.
- Atualização idempotente de `miau_oauth_private.pre_request()` liberando apenas `POST` nas três RPCs para o app `miauboxd`.

## Ordem de implantação em produção (somente após autorização)

1. Aplicar `docs/batch-60/award-books-candidate.sql` (habilita `best_book`, `worst_book`, `miauboxd_award_current_v3` e `book_categories` sem tocar na edição publicada nem nos votos existentes).
2. Aplicar `docs/batch-71/award-moderation-candidate.sql`.
3. Cadastrar o `user_id` da conta administradora pelo SQL Editor (`service_role`):

```sql
insert into miauboxd_award_private.admins (user_id, note)
values ('<auth-user-uuid>', 'Administradora Miauboxd')
on conflict (user_id) do nothing;
```

Observação sobre a edição 2026: enquanto 2026 continuar publicada sem livros aprovados, `miauboxd_award_current_v3` mantém `books_enabled = false` para não abrir categorias vazias no meio da votação. Livros passam a aparecer automaticamente em novas edições em rascunho ou caso a operadora autorize um roteiro específico para acrescentar indicados verificados.

## Conferência recomendada em aparelho e navegador

- **Usuário comum (Android e Web)**: abrir Premiações e confirmar que o botão e a gaveta **Indicações pendentes** não aparecem; confirmar que categorias oficiais e da comunidade continuam abrindo normalmente e que o voto funciona sem alterações.
- **Admin autenticada (Android e Web)**: abrir Premiações, tocar em **Indicações pendentes**, conferir capa, título, categoria, identificador de catálogo e contagem agregada. Em edição em rascunho, testar aprovar obra nova, vincular alias duplicado a obra já cadastrada e rejeitar indicação. Em edição já publicada/aberta, conferir aviso de somente leitura e botões bloqueados.
- **Responsividade**: validar 320 dp com fonte ampliada (2x) e desktop 1280 dp nas categorias (incluindo Melhor Livro e Pior Livro quando `books_enabled = true`) e na gaveta de moderação.
