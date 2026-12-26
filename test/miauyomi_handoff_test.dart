import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/miauyomi_handoff.dart';

MediaEntry comic({String id = 'local:1', List<String> ext = const []}) =>
    MediaEntry(
      id: id,
      kind: MediaKind.book,
      title: ' Obra Fictícia ',
      platforms: const ['Quadrinhos'],
      externalIds: ext,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/miauyomi');

  test('sem rota nativa não simula abertura', () async {
    final ok = await launchMiauyomi(channel, (
      action: MiauyomiAction.search,
      value: 'Obra Fictícia',
    ));
    expect(ok, isFalse);
  });

  test('envia só ação e valor público quando a rota existe', () async {
    Object? args;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          args = call.arguments;
          return true;
        });
    final ok = await launchMiauyomi(channel, (
      action: MiauyomiAction.open,
      value: 'mal:manga:1',
    ));
    expect(ok, isTrue);
    expect(args, {'action': 'open', 'value': 'mal:manga:1'});
  });

  test('rótulos', () {
    expect(miauyomiButtonLabel(MiauyomiAction.open), 'Abrir no Miauyomi');
    expect(miauyomiButtonLabel(MiauyomiAction.search), 'Procurar no Miauyomi');
  });

  test('vinculada abre; sem vínculo procura; não quadrinho não oferece', () {
    final linked = miauyomiHandoffFor(comic(ext: ['mal:manga:42']));
    expect(linked, (action: MiauyomiAction.open, value: 'mal:manga:42'));
    final free = miauyomiHandoffFor(comic());
    expect(free, (action: MiauyomiAction.search, value: 'Obra Fictícia'));
    expect(
      miauyomiHandoffFor(
        MediaEntry(id: 'x', kind: MediaKind.game, title: 'Jogo'),
      ),
      isNull,
    );
  });
}
