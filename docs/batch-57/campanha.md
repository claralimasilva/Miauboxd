# Campanha sazonal Patinhas do Ano

- Em 2026: 17–31 de dezembro; prévia da retrospectiva até 28/12 e final em 30/12. A votação coletiva continua condicionada à edição publicada no servidor.
- A partir de 2027: 1º de novembro a 7 de janeiro, incluindo a semana de divulgação da retrospectiva final (1º de janeiro).
- Popup na primeira abertura do Início durante a edição, uma vez por dispositivo/ano, respeitando rotas de onboarding e links. Banner abaixo do masthead e atalho compacto na Lista/Diário só durante a campanha. Sem requisições adicionais ao mostrar esses elementos.
- Hub separa retrospectiva pessoal da votação coletiva, com histórico e resultados na página de premiações.
- Atalhos permanentes do Diário em duas colunas em celular, quatro em telas largas e uma em telas muito estreitas ou texto ampliado.

## Arte aprovada de 2026
Adicionar na branch os três arquivos binários em `assets/`: `banner_patinhas_do_ano_2026_corrigido.gif`, `patinhas_banner_2026_estatico.png` e `patinhas_poster_2026.png`. O pubspec já inclui `assets/`. A faixa fica no bottom do AppBar, sem seta, com 48 dp de área de toque e proporção original. GIF até 28/12, PNG estático quando redução de movimento ou depois do prazo; imagem ausente usa texto nativo. O pôster é apenas a arte aprovada, com botões nativos e mensagem da fase. Próximas edições usam fallback dinâmico até receber arte própria. O protótipo da Lista não é asset.

## Segunda arte aprovada
O pôster vertical corrigido substitui o PNG anterior, preservando o nome `patinhas_poster_2026.png`. A página central Patinhas do Ano recebe `patinhas_evento_2026.gif` (uma única imagem animada, três quadros) e `patinhas_evento_2026_estatico.png` para movimento reduzido. Ambas as artes são exclusivas de 2026; manter botões nativos de navegação abaixo. O pacote final de cinco assets não inclui o protótipo da Lista. Não é necessário alterar pubspec.yaml.
