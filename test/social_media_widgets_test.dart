// ignore_for_file: deprecated_member_use
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_attachment_picker.dart';
import 'package:miauboxd/social_media_client.dart';
import 'package:miauboxd/social_media_widgets.dart';

const fakeId = '12345678-1234-1234-1234-123456789abc';

class _MediaFixture implements SocialMediaAccess {
  int opens = 0;

  @override
  Future<List<SocialMediaRef?>> presence(
    String user,
    List<SocialMediaTarget> targets,
  ) async => List.filled(targets.length, null);

  @override
  Future<SocialMediaRef> upload(
    String user,
    SocialMediaTarget target,
    SocialAttachmentDraft draft,
  ) async => (id: fakeId, type: draft.mimeType, giphyId: null);

  @override
  Future<SocialAttachmentDraft?> read(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  ) async {
    opens++;
    expect(target, publicationAttachmentTarget(fakeId));
    expect(ref.id, fakeId);
    return null;
  }

  @override
  Future<void> remove(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  ) async {}
}

void main() {
  testWidgets('the clip opens local and configured GIF choices', (
    tester,
  ) async {
    SocialAttachmentDraft? selected;
    final gif = SocialAttachmentDraft(
      Uint8List.fromList('GIF89a'.codeUnits),
      'image/gif',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              SocialMediaClip(
                value: null,
                onChanged: (draft) => selected = draft,
                pickOnlineGif: (_) async => gif,
              ),
              const Text('Postar'),
            ],
          ),
        ),
      ),
    );
    final clip = find.byTooltip('Anexar imagem ou GIF');
    expect(
      tester.getCenter(clip).dx,
      lessThan(tester.getCenter(find.text('Postar')).dx),
    );
    await tester.tap(clip);
    await tester.pumpAndSettle();
    expect(find.text('Escolher arquivo'), findsOneWidget);
    await tester.tap(find.text('Buscar GIF'));
    await tester.pumpAndSettle();
    expect(selected, same(gif));
  });

  testWidgets('the media renderer does not fetch an unopened GIF', (
    tester,
  ) async {
    final service = _MediaFixture();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SocialMediaInline(
            service: service,
            user: 'test-user',
            target: publicationAttachmentTarget(fakeId),
            reference: (id: fakeId, type: 'image/gif', giphyId: null),
          ),
        ),
      ),
    );
    expect(service.opens, 0);
    await tester.tap(find.text('Ver GIF'));
    await tester.pumpAndSettle();
    expect(service.opens, 1);
    expect(find.text('Anexo indisponível. Fechar'), findsOneWidget);
  });
}
