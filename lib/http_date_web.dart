// IMF-fixdate is the standard format for HTTP Retry-After dates.
DateTime parse(String value) {
  final match = RegExp(
    r'^[A-Za-z]{3}, (\d{2}) ([A-Za-z]{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$',
  ).firstMatch(value.trim());
  if (match == null) throw const FormatException('Invalid HTTP date');
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final month = months.indexOf(match[2]!) + 1;
  final day = int.parse(match[1]!),
      year = int.parse(match[3]!),
      hour = int.parse(match[4]!),
      minute = int.parse(match[5]!),
      second = int.parse(match[6]!);
  if (month < 1 ||
      day < 1 ||
      day > 31 ||
      hour > 23 ||
      minute > 59 ||
      second > 59) {
    throw const FormatException('Invalid HTTP date');
  }
  final date = DateTime.utc(year, month, day, hour, minute, second);
  if (date.month != month || date.day != day) {
    throw const FormatException('Invalid HTTP date');
  }
  return date;
}
