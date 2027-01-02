// Keep the portable codec identical to Miau Viagens; ignore only its style lint.
// ignore_for_file: use_null_aware_elements

import 'dart:convert';

/// Local, untrusted handoff: never carries an account identity or authorizes
/// writes. Both sender and recipient require an explicit user action.
enum TravelHandoffAction {
  duo('miau-duo', 'plan'),
  carro('miau-carro', 'road-trip-checklist'),
  remedios('miau-remedios', 'medication-packing-period'),
  boxd('miauboxd', 'travel-media-selection');

  const TravelHandoffAction(this.target, this.operation);
  final String target;
  final String operation;
}

class TravelHandoff {
  TravelHandoff({
    required this.action,
    String? title,
    String? start,
    String? end,
    String? destination,
    String? mediaKind,
  }) : fields = Map.unmodifiable({
         if (title != null) 'title': title.trim(),
         if (start != null) 'start': start,
         if (end != null) 'end': end,
         if (destination != null) 'destination': destination.trim(),
         if (mediaKind != null) 'mediaKind': mediaKind,
       }) {
    _validate();
  }

  static const schema = 'miau.travel.handoff';
  static const version = 1;
  static const maxBytes = 4096;
  static const mediaKinds = {'book', 'movie', 'series', 'anime'};
  final TravelHandoffAction action;
  final Map<String, String> fields;

  static DateTime? date(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
    final result = DateTime.tryParse(value);
    if (result == null || result.year < 1900 || result.year > 2200) return null;
    final canonical =
        '${result.year.toString().padLeft(4, '0')}-'
        '${result.month.toString().padLeft(2, '0')}-'
        '${result.day.toString().padLeft(2, '0')}';
    if (canonical != value) return null;
    return DateTime.utc(result.year, result.month, result.day);
  }

  static bool _validText(String value, int limit) =>
      value == value.trim() &&
      value.isNotEmpty &&
      value.length <= limit &&
      !RegExp(r'[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]')
          .hasMatch(value);

  Never _invalid() => throw const FormatException(
    'Dados de integração inválidos ou incompatíveis.',
  );

  void _validate() {
    final keys = fields.keys.toSet();
    final required = switch (action) {
      TravelHandoffAction.duo => {'title', 'start', 'end'},
      TravelHandoffAction.carro => {'title', 'start'},
      TravelHandoffAction.remedios => {'start', 'end'},
      TravelHandoffAction.boxd => {'title', 'mediaKind'},
    };
    final allowed = {
      ...required,
      if (action == TravelHandoffAction.duo) 'destination',
    };
    if (!keys.containsAll(required) || !allowed.containsAll(keys)) _invalid();
    for (final entry in fields.entries) {
      switch (entry.key) {
        case 'title':
          if (!_validText(entry.value, 120)) _invalid();
        case 'destination':
          if (!_validText(entry.value, 160)) _invalid();
        case 'start':
        case 'end':
          if (date(entry.value) == null) _invalid();
        case 'mediaKind':
          if (!mediaKinds.contains(entry.value)) _invalid();
        default:
          _invalid();
      }
    }
    final start = fields['start'];
    final end = fields['end'];
    if (start != null && end != null) {
      final days = date(end)!.difference(date(start)!).inDays + 1;
      if (days < 1 || (action == TravelHandoffAction.remedios && days > 366)) {
        _invalid();
      }
    }
  }

  /// Exact JSON shape, with no local IDs, tokens, attachments, health details
  /// or relationship/financial data. Never log the resulting string.
  String encode() {
    final result = jsonEncode({
      'schema': schema,
      'version': version,
      'target': action.target,
      'action': action.operation,
      'payload': fields,
    });
    if (utf8.encode(result).length > maxBytes) _invalid();
    return result;
  }

  /// Accept only the declared target/action, canonical encoder shape and
  /// bounded fields. Reject duplicate keys, extras and unknown versions by
  /// comparing the re-encoded envelope to the original.
  factory TravelHandoff.decode(String raw, TravelHandoffAction expected) {
    Never invalid() => throw const FormatException(
      'Dados de integração inválidos ou incompatíveis.',
    );
    if (raw.length > maxBytes || utf8.encode(raw).length > maxBytes) invalid();
    final Object? json = jsonDecode(raw);
    if (json is! Map<String, dynamic> ||
        json['schema'] != schema ||
        json['version'] is! int ||
        json['version'] != version ||
        json['target'] != expected.target ||
        json['action'] != expected.operation ||
        json['payload'] is! Map<String, dynamic>) {
      invalid();
    }
    final payload = json['payload'] as Map<String, dynamic>;
    if (payload.values.any((value) => value is! String)) invalid();
    final result = TravelHandoff(
      action: expected,
      title: payload['title'] as String?,
      start: payload['start'] as String?,
      end: payload['end'] as String?,
      destination: payload['destination'] as String?,
      mediaKind: payload['mediaKind'] as String?,
    );
    if (result.encode() != raw) invalid();
    return result;
  }
}
