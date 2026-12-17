import 'http_date_web.dart'
    if (dart.library.io) 'http_date_native.dart'
    as platform;

DateTime parseMiauHttpDate(String value) => platform.parse(value);
