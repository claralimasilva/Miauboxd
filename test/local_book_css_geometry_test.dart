import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_book_css.dart';

void main() {
  test(
    'relative title sizing inherits once and margins use containing width',
    () {
      final rules = LocalBookCss.parse(
        'body {font-size: 125%} '
        'p.number {font-size: 1em; margin-top: 17%; margin-bottom: 2em; '
        'line-height: 1.033; text-align: center} '
        'p.title {font-size: 180%; margin: 0 0 2em; line-height: 1; '
        'text-align: center}',
      );
      final parent = LocalBookCss.resolve(rules, 'body', null, null, {});
      final wrapper = LocalBookCss.resolve(rules, 'div', null, null, parent);
      final number = LocalBookCss.resolve(rules, 'p', 'number', null, wrapper);
      final title = LocalBookCss.resolve(rules, 'p', 'title', null, wrapper);
      expect(wrapper['font-size'], 1.25);
      expect(number['font-size'], 1.25);
      expect(title['font-size'], 2.25);
      expect(title['line-height'], 1.0);
      expect(number['line-height'], 1.033);
      expect(title['text-align'], 'center');
      expect(
        LocalBookCss.resolveMargin(
          number['margin-top'],
          fontSize: 25,
          contentWidth: 280,
          limit: 96,
        ),
        closeTo(47.6, .001),
      );
      expect(
        LocalBookCss.resolveMargin(
          title['margin-bottom'],
          fontSize: 45,
          contentWidth: 280,
          limit: 96,
        ),
        90,
      );
      expect(
        LocalBookCss.resolveMargin(
          title['margin-bottom'],
          fontSize: 100,
          contentWidth: 280,
          limit: 96,
        ),
        96,
      );

      final body = LocalBookCss.resolve(rules, 'p', null, null, wrapper);
      expect(body['font-size'], 1.25);
      expect(body.containsKey('margin-bottom'), false);
      final override = LocalBookCss.resolve(
        rules,
        'p',
        'title',
        'font-size: 100%; margin-bottom: 6px',
        wrapper,
      );
      expect(override['font-size'], 1.25);
      expect(override['margin-bottom'], 6.0);
    },
  );

  test(
    'unsupported or excessive size and percentage do not reach renderer',
    () {
      for (final value in ['0em', '15em', 'calc(1em)', 'url(bad)', '-2em']) {
        expect(LocalBookCss.declarations('font-size: $value'), isEmpty);
      }
      expect(LocalBookCss.declarations('margin-top: 999%'), isEmpty);
      expect(LocalBookCss.declarations('margin-bottom: 999em'), isEmpty);
    },
  );
}
