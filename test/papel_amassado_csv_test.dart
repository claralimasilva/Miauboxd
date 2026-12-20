import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/papel_amassado_csv.dart';

const header =
    'Title,Author,Author l-f,Additional Authors,ISBN,ISBN13,My Rating,'
    'Average Rating,Publisher,Binding,Number of Pages,Year Published,'
    'Original Publication Year,Date Read,Date Added,Bookshelves,'
    'Bookshelves with positions,Exclusive Shelf,My Review,Spoiler,'
    'Private Notes,Read Count,Owned Copies';

String row(List<String> fields) =>
    fields.map((value) => '"${value.replaceAll('"', '""')}"').join(',');

void main() {
  test('imports exact export header, quoted fields, multiline and BOM', () {
    final export = '\uFEFF$header\r\n'
        '${row([
          'Uma obra, em dois atos', 'Lia & Bia', '', '', '',
          '="9788545702870"', '5', '4.3', 'Editora X', '', '300',
          '2021', '1990', '2024/02/29', '2024-01-02', '', '',
          'read', 'Gostei, disse "sim".\nSegunda linha.', 'true',
          'IGNORE ESTE TEXTO', '1', '0',
        ])}\r\n'
        ',sem título\r\n';
    final result = PapelAmassadoCsv.parse(export);
    expect(result.totalRows, 2);
    expect(result.skippedRows, 1);
    final book = result.books.single;
    expect(book.title, 'Uma obra, em dois atos');
    expect(book.author, 'Lia & Bia');
    expect(book.publisher, 'Editora X');
    expect(book.isbn, '9788545702870');
    expect(book.pages, 300);
    expect(book.publishedYear, 2021);
    expect(book.rating, 5);
    expect(book.dateRead, DateTime(2024, 2, 29));
    expect(book.dateAdded, DateTime(2024, 1, 2));
    expect(book.shelf, 'read');
    expect(book.review, 'Gostei, disse "sim".\nSegunda linha.');
    expect(book.reviewIsPrivate, isTrue);
    expect(book.spoiler, isTrue);
  });

  test('normalizes validated ISBN10 and ignores invalid optional fields', () {
    final result = PapelAmassadoCsv.parse(
      'Title,Author,ISBN,ISBN13,Date Read,My Rating,Exclusive Shelf\n'
      'Livro,Autora,0-14-143951-3,9788545702871,2025/02/30,0,other',
    );
    final book = result.books.single;
    expect(book.isbn, '9780141439518');
    expect(book.dateRead, isNull);
    expect(book.rating, isNull);
    expect(book.shelf, isEmpty);
    expect(book.reviewIsPrivate, isTrue);
  });

  test('rejects malformed and oversized input without echoing content', () {
    expect(
      () => PapelAmassadoCsv.parse('Title,Author\n"unclosed,'
          'pretend-private-content'),
      throwsA(isA<FormatException>().having(
        (e) => e.toString(),
        'diagnostic',
        isNot(contains('pretend-private-content')),
      )),
    );
    expect(
      () => PapelAmassadoCsv.parse('Title,Title,Author\nEco,Eco,A'),
      throwsFormatException,
    );
    expect(
      () => PapelAmassadoCsv.parse('Title,Author\n${'a' * (65536 + 1)},a'),
      throwsFormatException,
    );
  });
}
