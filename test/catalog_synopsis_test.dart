import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/catalog_synopsis.dart';

void main() {
  test('decodes numeric and named entities from catalog synopsis', () {
    expect(
      cleanCatalogSynopsis(
        '#1&#xa0;NEW YORK TIMES&#160;BESTSELLER&nbsp;•&#xa0;'
        'From the author of Timeline &amp; Sphere. Crichton&#8217;s story.',
      ),
      '#1 NEW YORK TIMES BESTSELLER • From the author of Timeline & Sphere. '
      'Crichton’s story.',
    );
  });

  test('preserves readable paragraph breaks and discards non-content HTML', () {
    expect(
      cleanCatalogSynopsis(
        '<p>Primeiro <b>parágrafo</b>.</p><p>Segundo.<br>Outro trecho.</p>'
        '<script>bad()</script><style>bad</style>',
      ),
      'Primeiro parágrafo.\n\nSegundo.\nOutro trecho.',
    );
    expect(
      cleanCatalogSynopsis('  Texto normal.\nOutro trecho. '),
      'Texto normal.\nOutro trecho.',
    );
    expect(cleanCatalogSynopsis(null), '');
  });
}
