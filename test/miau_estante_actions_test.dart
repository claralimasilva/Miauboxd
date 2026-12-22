import 'dart:async';
import 'dart:typed_data';

// TODO: migrate with the rest of Miauboxd when Material UI is a dependency.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/miau_estante_actions.dart';
import 'package:miauboxd/miau_estante_delivery.dart';

class _Delivery implements MiauEstanteDelivery {
  int uploads = 0;
  int removes = 0;
  final pairingCodes = <String>[];
  String? knownLink;
  Completer<String>? pending;

  @override
  Future<String?> linkedId(String workId) async => knownLink;
  @override
  Future<String> send(EstanteEpub ebook, bool Function() current) async {
    expect(current(), true);
    uploads++;
    final waiting = pending;
    if (waiting != null) return waiting.future;
    knownLink = 'fixture-copy';
    return 'fixture-copy';
  }

  @override
  Future<void> unlink(String id, bool Function() current) async {
    expect(current(), true);
    removes++;
    knownLink = null;
  }

  @override
  Future<String> confirmPairing(String code, bool Function() current) async {
    expect(current(), true);
    pairingCodes.add(code);
    return 'fixture-device';
  }

  @override
  Future<void> revokePairing(String deviceId, bool Function() current) async {}
}

void main() {
  testWidgets(
    'reader pairing submits the code only after explicit confirmation',
    (tester) async {
      final api = _Delivery();
      String? device;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  device = await showMiauEstantePairing(
                    context: context,
                    delivery: api,
                    current: () => true,
                  );
                },
                child: const Text('Abrir pareamento'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir pareamento'));
      await tester.pumpAndSettle();
      expect(find.text('Vincular leitor'), findsOneWidget);
      expect(find.text('Código mostrado no leitor'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField), 'ABC123');
      await tester.pump();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(api.pairingCodes, isEmpty);
      expect(device, isNull);

      await tester.tap(find.text('Abrir pareamento'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'ABC123');
      await tester.pump();
      await tester.tap(find.text('Vincular'));
      await tester.pumpAndSettle();
      expect(api.pairingCodes, ['ABC123']);
      expect(device, 'fixture-device');
    },
  );

  testWidgets(
    'EPUB upload is opt-in and removing the remote copy is separate',
    (tester) async {
      final api = _Delivery();
      final scope = ValueNotifier(0);
      final attachment = ValueNotifier(0);
      int fileReads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiauEstanteActions(
              delivery: api,
              workId: 'fixture-work',
              readEpub: () async {
                fileReads++;
                return (
                  workId: 'fixture-work',
                  title: 'Fixture',
                  author: null,
                  bytes: Uint8List(10),
                );
              },
              scopeRevision: scope,
              attachmentRevision: attachment,
              canSend: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(api.uploads, 0);
      expect(fileReads, 0);
      await tester.tap(find.byTooltip('Enviar ao Miau Estante'));
      await tester.pumpAndSettle();
      expect(api.uploads, 1);
      expect(fileReads, 1);
      expect(find.byTooltip('Disponível no Miau Estante'), findsOneWidget);
      attachment.value++;
      await tester.pumpAndSettle();
      expect(find.byTooltip('Disponível no Miau Estante'), findsNothing);
      expect(
        find.byTooltip(
          'Cópia vinculada no Miau Estante (versão não confirmada)',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Remover do Miau Estante'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remover da nuvem'));
      await tester.pumpAndSettle();
      expect(api.removes, 1);
      expect(fileReads, 1);

      api.pending = Completer<String>();
      await tester.tap(find.byTooltip('Enviar ao Miau Estante'));
      await tester.pump();
      scope.value++;
      api.pending!.complete('stale-other-account');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Disponível no Miau Estante'), findsNothing);
      expect(find.byTooltip('Remover do Miau Estante'), findsNothing);
    },
  );
}
