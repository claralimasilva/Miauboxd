import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/social_remote_library.dart';
import 'package:miauboxd/social_report_button.dart';

Map<String, Object?> _event(
  String id,
  String type,
  int kind, {
  int? episode,
  int status = 1,
  double? rating,
  int? emotion,
}) => {
  'id': id,
  'user_id': 'friend',
  'author': {'username': 'miau'},
  'happened_at': '2026-12-17T10:00:00Z',
  'episode': episode,
  'event_type': type,
  'work': {
    'work_key': id,
    'kind': kind,
    'status': status,
    'favorite': false,
    'title': 'O Corpo $id',
    'catalog_id': 'tmdb:tv:1',
    'platform': 0,
    'feed_rating': rating,
    'feed_emotion': emotion,
  },
  'body': null,
  'spoiler_reported': false,
};

void main() {
  for (final (width, scale) in [(320.0, 1.6), (412.0, 1.0), (1000.0, 1.0)]) {
    testWidgets('activity card is short and consistent at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 4000);
      addTearDown(tester.view.reset);
      FlutterSecureStorage.setMockInitialValues({
        MiauCloud.sessionKey: jsonEncode({
          'user': {'id': 'owner'},
          'access_token': 'access',
          'refresh_token': 'refresh',
          'local_expiry': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        }),
      });
      final events = {
        'Assistiu ao episódio 7': _event('a', 'activity', 0, episode: 7),
        'Avaliou o episódio 7': _event('b', 'rating', 0, episode: 7, rating: 4),
        'Avaliou': _event('c', 'rating', 1, rating: 4),
        'Registrou uma emoção': _event('d', 'rating', 1, emotion: 1),
        'Está jogando': _event('g', 'activity', 3),
        'Concluiu': _event('h', 'activity', 2, status: 2),
        'Assistiu': _event('i', 'activity', 1, status: 2),
        'Leu': _event('e', 'activity', 4, status: 2),
        'Atualizou a leitura': _event('f', 'activity', 4, episode: 100000),
      };
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: SocialFeedPage(
            user: 'owner',
            embedded: width == 320,
            hideActivityConversation: width == 320,
            clientFactory: () => MockClient(
              (_) async => http.Response.bytes(
                utf8.encode(jsonEncode(events.values.toList())),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Curtidas e respostas'),
        width == 320 ? findsNothing : findsWidgets,
      );
      for (final MapEntry(key: label, value: event) in events.entries) {
        final title = 'O Corpo ${event['id']}';
        expect(find.textContaining(title), findsOneWidget, reason: label);
        final card = find.ancestor(
          of: find.text(title),
          matching: find.byType(Card),
        );
        expect(
          find.descendant(of: card, matching: find.text(label)),
          findsOneWidget,
          reason: label,
        );
        final report = find.descendant(
          of: card,
          matching: find.byType(SocialReportButton),
        );
        expect(
          tester.widget<SocialReportButton>(report).scope,
          event['event_type'] == 'rating' ? 0 : 3,
        );
        // Beside the author, never on a line of its own.
        final header = tester.getRect(
          find.ancestor(of: report, matching: find.byType(ListTile)),
        );
        final flag = tester.getRect(report);
        expect(flag.top >= header.top && flag.bottom <= header.bottom, isTrue);
        expect(
          tester.getRect(find.text(title)).top,
          greaterThan(header.bottom - 1),
        );
      }
      expect(tester.takeException(), isNull);
    });
  }
}
