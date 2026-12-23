import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The same event crosses SQL, the dispatcher, Android and Dart.
void main() {
  String read(String path) => File(path).readAsStringSync();
  final sql = read('supabase/sql/batch_69_juntos_invite_push.sql');
  final edge = read('supabase/functions/miau-android-social-push/index.ts');
  final service = read('android-res/kotlin/SocialPushService.kt');
  final activity = read('android-res/kotlin/MainActivity.kt');
  final library = read('lib/library_screen.dart');
  const group = '40000000-0000-0000-0000-00000000000a';
  const event = 'juntos:$group:1797986400123456';

  test('the event format is accepted at every step', () {
    expect(sql, contains("'juntos:'||p_group::text||':'||"));
    final dispatcher = RegExp(r'!/(\^juntos:.*?)/\.test').firstMatch(edge)!;
    final android = RegExp(r'Regex\("(\^juntos:.*?)"\)').firstMatch(service)!;
    expect(RegExp(dispatcher.group(1)!).hasMatch(event), isTrue);
    expect(RegExp(android.group(1)!).firstMatch(event)!.group(1), group);
    for (final bad in ['juntos:$group', 'juntos:x:1', '$event:2', group]) {
      expect(RegExp(dispatcher.group(1)!).hasMatch(bad), isFalse);
      expect(RegExp(android.group(1)!).hasMatch(bad), isFalse);
    }
  });

  test('delivery stays off by default and never carries the work', () {
    final flag = RegExp(r'env\("MIAU_JUNTOS_INVITE_PUSH_ENABLED"\)==="true"');
    expect(flag.allMatches(edge), hasLength(2));
    expect(service, contains('"10" -> "juntos"'));
    expect(service, contains('"10" -> "Você recebeu um convite no Juntos."'));
    for (final name in ['collect', 'target']) {
      expect(sql, contains('miauboxd_android_juntos_invite_$name'));
      expect(edge, contains('miauboxd_android_juntos_invite_$name'));
    }
  });

  test('only the account that received it opens the invitation', () {
    for (final extra in ['juntosGroup', 'juntosOwner', 'juntosDevice']) {
      expect(service, contains('.putExtra("$extra"'));
      expect(service, contains('getStringExtra("$extra")'));
      expect(activity, contains('"$extra"'));
    }
    expect(activity, contains('"juntos" to pendingJuntos'));
    expect(library, contains("juntos['owner'] != cloud.userId"));
  });
}
