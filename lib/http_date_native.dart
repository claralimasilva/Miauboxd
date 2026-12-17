import 'dart:io';

DateTime parse(String value) {
  try {
    return HttpDate.parse(value);
  } on HttpException {
    throw const FormatException('Invalid HTTP date');
  }
}
