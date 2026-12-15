part of 'library.dart';

/// Weekly reminder in the device's local time. Weekdays use ISO 1–7.
class WorkReminder {
  WorkReminder({
    required this.hour,
    required this.minute,
    required Iterable<int> weekdays,
  }) : weekdays = Set<int>.unmodifiable(weekdays) {
    if (hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59 ||
        this.weekdays.isEmpty ||
        this.weekdays.any((day) => day < 1 || day > 7)) {
      throw const FormatException('Lembrete inválido.');
    }
  }

  final int hour;
  final int minute;
  final Set<int> weekdays;

  Map<String, Object?> toJson() => {
    'hour': hour,
    'minute': minute,
    'weekdays': weekdays.toList()..sort(),
  };

  factory WorkReminder.fromJson(Map<String, dynamic> json) => WorkReminder(
    hour: json['hour'] as int,
    minute: json['minute'] as int,
    weekdays: (json['weekdays'] as List).cast<int>(),
  );
}
