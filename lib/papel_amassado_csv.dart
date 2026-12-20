/// Local parser for the Goodreads-compatible Papel Amassado export.
/// This reader does not publish anything; review and note fields stay private.
class PapelAmassadoCsv {
  static const _maxChars = 5 * 1024 * 1024;
  static const _maxDataRows = 20000;
  static const _maxColumns = 100;
  static const _maxFieldChars = 64 * 1024;

  static PapelAmassadoImport parse(String text) {
    if (text.length > _maxChars) {
      throw const FormatException('A planilha passa do limite de tamanho.');
    }
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    final all = _parseRows(text);
    if (all.isEmpty) throw const FormatException('A planilha está vazia.');
    final columns = <String, int>{};
    for (var i = 0; i < all.first.length; i++) {
      final key = all.first[i].trim().toLowerCase();
      if (columns.containsKey(key)) {
        throw const FormatException('A planilha tem colunas repetidas.');
      }
      columns[key] = i;
    }
    if (!columns.containsKey('title') || !columns.containsKey('author')) {
      throw const FormatException(
        'A planilha precisa das colunas Title e Author.',
      );
    }
    String value(List<String> row, String key) {
      final index = columns[key];
      return index != null && index < row.length ? row[index].trim() : '';
    }

    String first(List<String> row, List<String> keys) {
      for (final key in keys) {
        final field = value(row, key);
        if (field.isNotEmpty) return field;
      }
      return '';
    }

    final books = <PapelAmassadoBook>[];
    var total = 0;
    for (final row in all.skip(1)) {
      if (row.every((item) => item.trim().isEmpty)) continue;
      total++;
      final title = value(row, 'title');
      final author = value(row, 'author');
      final publisher = value(row, 'publisher');
      if (title.isEmpty ||
          title.length > 512 ||
          author.length > 512 ||
          publisher.length > 512 ||
          row.length > all.first.length) {
        continue;
      }
      final isbn13 = _isbn(value(row, 'isbn13'));
      final rating = int.tryParse(value(row, 'my rating'));
      final shelf = value(row, 'exclusive shelf').toLowerCase();
      final dateAdded = _date(value(row, 'date added'));
      final dateRead = _date(
        first(row, ['date read', 'date finished', 'date completed']),
      );
      final started = _date(
        first(row, ['date started', 'date started reading', 'start date']),
      );
      final dateStarted =
          dateRead != null && started != null && started.isAfter(dateRead)
          ? null
          : started;
      final authors = <String>{
        if (author.isNotEmpty) author,
        if (value(row, 'additional authors').isNotEmpty)
          value(row, 'additional authors'),
      };
      books.add(
        PapelAmassadoBook(
          title: title,
          author: authors.join(', '),
          publisher: publisher,
          isbn: isbn13.isNotEmpty ? isbn13 : _isbn(value(row, 'isbn')),
          shelf: switch (shelf) {
            'read' || 'currently-reading' || 'to-read' => shelf,
            'abandoned' || 'did-not-finish' || 'dnf' => 'abandoned',
            'paused' || 'on-hold' => 'paused',
            _ => '',
          },
          review: value(row, 'my review'),
          pages: _positive(value(row, 'number of pages'), 100000),
          publishedYear:
              _positive(value(row, 'year published'), 9999) ??
              _positive(value(row, 'original publication year'), 9999),
          rating: rating != null && rating >= 1 && rating <= 5 ? rating : null,
          dateRead: dateRead,
          dateAdded: dateAdded,
          dateStarted: dateStarted,
          details: {
            if (dateAdded != null) 'dateAdded': _calendarDate(dateAdded),
            if (dateStarted != null) 'dateStarted': _calendarDate(dateStarted),
            if (dateRead != null) 'dateRead': _calendarDate(dateRead),
            for (final (key, column) in const [
              ('sourceId', 'book id'),
              ('authorSort', 'author l-f'),
              ('averageRating', 'average rating'),
              ('binding', 'binding'),
              ('originalYear', 'original publication year'),
              ('shelves', 'bookshelves'),
              ('shelfPositions', 'bookshelves with positions'),
              ('originalStatus', 'exclusive shelf'),
              ('privateNotes', 'private notes'),
              ('readCount', 'read count'),
              ('ownedCopies', 'owned copies'),
            ])
              if (value(row, column).isNotEmpty) key: value(row, column),
          },
          spoiler: const {
            'true',
            'yes',
            '1',
          }.contains(value(row, 'spoiler').toLowerCase()),
        ),
      );
    }
    return PapelAmassadoImport(List.unmodifiable(books), total);
  }

  static List<List<String>> _parseRows(String text) {
    final records = <List<String>>[];
    var fields = <String>[];
    var field = StringBuffer();
    var quoted = false;
    var closed = false;
    void append(int code) {
      field.writeCharCode(code);
      if (field.length > _maxFieldChars) {
        throw const FormatException('A planilha contém um campo muito longo.');
      }
    }

    void endField() {
      if (fields.length >= _maxColumns) {
        throw const FormatException('A planilha tem colunas demais.');
      }
      fields.add(field.toString());
      field = StringBuffer();
      closed = false;
    }

    void endRow() {
      endField();
      if (records.length >= _maxDataRows + 1) {
        throw const FormatException('A planilha tem linhas demais.');
      }
      records.add(fields);
      fields = [];
    }

    for (var i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (quoted) {
        if (c != 34) {
          append(c);
        } else if (i + 1 < text.length && text.codeUnitAt(i + 1) == 34) {
          append(c);
          i++;
        } else {
          quoted = false;
          closed = true;
        }
      } else if (c == 44) {
        endField();
      } else if (c == 10 || c == 13) {
        if (c == 13 && i + 1 < text.length && text.codeUnitAt(i + 1) == 10) i++;
        endRow();
      } else if (c == 34 && field.isEmpty && !closed) {
        quoted = true;
      } else if (c == 34 || closed) {
        throw const FormatException('Aspas inválidas na planilha.');
      } else {
        append(c);
      }
    }
    if (quoted) throw const FormatException('Há um campo sem fechar aspas.');
    if (field.isNotEmpty || fields.isNotEmpty || closed) endRow();
    return records;
  }

  static int? _positive(String value, int max) {
    final n = int.tryParse(value);
    return n != null && n > 0 && n <= max ? n : null;
  }

  static DateTime? _date(String value) {
    final parts = RegExp(r'^(\d{4})[-/](\d{2})[-/](\d{2})$').firstMatch(value);
    if (parts == null) return null;
    final year = int.parse(parts[1]!);
    final month = int.parse(parts[2]!);
    final day = int.parse(parts[3]!);
    final date = DateTime(year, month, day);
    return year > 0 &&
            date.year == year &&
            date.month == month &&
            date.day == day
        ? date
        : null;
  }

  static String _calendarDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static String _isbn(String raw) {
    // Goodreads sometimes pads ISBNs with literal spreadsheet wrappers.
    final value = raw
        .replaceFirstMapped(RegExp(r'^\s*=\s*"([^"]+)"\s*$'), (m) => m[1]!)
        .replaceAll(RegExp(r'[\s-]'), '')
        .toUpperCase();
    if (RegExp(r'^97[89]\d{10}$').hasMatch(value)) {
      return _checkDigit(value.substring(0, 12)) == int.parse(value[12])
          ? value
          : '';
    }
    if (value == '0000000000' || !RegExp(r'^\d{9}[\dX]$').hasMatch(value)) {
      return '';
    }
    var weighted = 0;
    for (var i = 0; i < 10; i++) {
      weighted += (10 - i) * (value[i] == 'X' ? 10 : int.parse(value[i]));
    }
    if (weighted % 11 != 0) return '';
    final prefix = '978${value.substring(0, 9)}';
    return '$prefix${_checkDigit(prefix)}';
  }

  static int _checkDigit(String prefix) {
    var weighted = 0;
    for (var i = 0; i < 12; i++) {
      weighted += int.parse(prefix[i]) * (i.isEven ? 1 : 3);
    }
    return (10 - weighted % 10) % 10;
  }
}

class PapelAmassadoImport {
  const PapelAmassadoImport(this.books, this.totalRows);
  final List<PapelAmassadoBook> books;
  final int totalRows;
  int get skippedRows => totalRows - books.length;
}

class PapelAmassadoBook {
  const PapelAmassadoBook({
    required this.title,
    required this.author,
    required this.publisher,
    required this.isbn,
    required this.shelf,
    required this.review,
    required this.pages,
    required this.publishedYear,
    required this.rating,
    required this.dateRead,
    required this.dateAdded,
    this.dateStarted,
    this.details = const {},
    required this.spoiler,
  });

  final String title;
  final String author;
  final String publisher;
  final String isbn;
  final String shelf;
  final String review;
  final int? pages;
  final int? publishedYear;
  final int? rating;
  final DateTime? dateRead;
  final DateTime? dateAdded;
  final DateTime? dateStarted;
  final Map<String, String> details;
  final bool spoiler;
  bool get reviewIsPrivate => true;
}
