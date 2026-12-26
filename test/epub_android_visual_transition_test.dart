import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/epub_renderer_host_android.dart';
import 'package:miauboxd/epub_renderer_snapshot.dart';

EpubRendererSnapshot snapshot(String text) => EpubRendererSnapshot.build(
  [
    (
      text: text,
      role: EpubSnapshotRole.heading,
      assetKey: 'fixture',
      weight: 700,
      style: null,
    ),
  ],
  {'fixture': (bytes: Uint8List(24), permission: 4)},
  theme: (
    fontSize: 18,
    lineHeight: 1.6,
    sideMargin: 18,
    topMargin: 8,
    ink: 0xffeeeeee,
    paper: 0xff201820,
    dark: true,
  ),
  textSizes: (body: 18, heading: 22.5),
)!;

void main() {
  testWidgets('no fallback font during the next section visual wait', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const codec = StandardMethodCodec();
    int opens = 0;
    String name(int id) => 'com.clara.miauboxd/epub_font_view/$id';
    for (final id in [10, 11, 12]) {
      messenger.setMockMethodCallHandler(MethodChannel(name(id)), (call) async {
        if (call.method == 'open') opens++;
        return true;
      });
    }
    Future<void> native(int id, String method) async {
      await messenger.handlePlatformMessage(
        name(id),
        codec.encodeMethodCall(MethodCall(method)),
        (_) {},
      );
      await tester.pump();
    }

    Future<void> show(String text) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (context) => buildIsolatedEpubAndroidSection(
              context,
              snapshot(text),
              Text('native fallback: $text'),
              () {},
              (_) {},
              platformViewForTesting: (generation, created) {
                final id = 10 + generation;
                return _FixturePlatform(
                  key: ValueKey(id),
                  id: id,
                  created: created,
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
    }

    final cover = find.byKey(const ValueKey('epub-font-loading-cover'));
    await show('First title');
    expect(cover, findsOneWidget);
    final covering = tester.widget<ColoredBox>(cover);
    expect(covering.color, const Color(0xff201820));
    final stack = tester.widget<Stack>(
      find.ancestor(of: cover, matching: find.byType(Stack)).first,
    );
    expect(stack.children.last, same(covering));
    expect(stack.children[1], isA<IgnorePointer>());
    expect((stack.children[1] as IgnorePointer).ignoring, isTrue);
    final platform = stack.children[1] as IgnorePointer;
    expect((platform.child as ExcludeSemantics).child, isA<_FixturePlatform>());
    expect(find.text('Carregando fontes…'), findsOneWidget);
    expect(find.text('native fallback: First title'), findsNothing);
    expect(opens, 1);
    await native(10, 'ready');
    expect(find.text('Carregando fontes…'), findsNothing);
    expect(cover, findsNothing);
    await show('First title');
    expect(opens, 1);
    expect(find.text('Carregando fontes…'), findsNothing);
    await show('Second title');
    expect(opens, 2);
    expect(find.text('Carregando fontes…'), findsOneWidget);
    expect(find.text('native fallback: Second title'), findsNothing);
    await native(10, 'ready');
    expect(find.text('Carregando fontes…'), findsOneWidget);
    await native(11, 'fallback');
    expect(find.text('native fallback: Second title'), findsOneWidget);
    expect(cover, findsNothing);
    expect(find.text('Carregando fontes…'), findsNothing);
    await show('Third title');
    expect(cover, findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
    expect(find.text('native fallback: Third title'), findsOneWidget);
    expect(cover, findsNothing);
    await native(12, 'ready');
    expect(find.text('native fallback: Third title'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    for (final id in [10, 11, 12]) {
      messenger.setMockMethodCallHandler(MethodChannel(name(id)), null);
    }
  });
}

class _FixturePlatform extends StatefulWidget {
  const _FixturePlatform({super.key, required this.id, required this.created});
  final int id;
  final ValueChanged<int> created;

  @override
  State<_FixturePlatform> createState() => _FixturePlatformState();
}

class _FixturePlatformState extends State<_FixturePlatform> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.created(widget.id);
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
