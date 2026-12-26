import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/kosync_progress_preview.dart';
import 'package:miauboxd/kosync_resume_baseline.dart';

void main() {
  const token = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const doc = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  const location = 'epub-v1:2';
  KoSyncPreview marker(int stamp, String pointer, double fraction) => (
    status: KoSyncPreviewStatus.found,
    pointer: pointer,
    fraction: fraction,
    updatedAt: DateTime.fromMillisecondsSinceEpoch(stamp, isUtc: true),
  );
  final old = marker(1000, 'old', .8);
  final baseline = KoSyncResumeBaseline.capture(
    token: token,
    document: doc,
    location: location,
    preview: old,
  )!;

  bool may(
    KoSyncPreview remote, {
    String? local = location,
    KoSyncResumeBaseline? checkpoint,
    String epoch = token,
    String document = doc,
  }) => canResumeKoSyncAutomatically(
    localLocation: local,
    token: epoch,
    document: document,
    baseline: checkpoint,
    fresh: remote,
  );

  test('clean sequential resume follows server receipt, not furthest page', () {
    final decoded = KoSyncResumeBaseline.decode(baseline.encode())!;
    expect(may(old, checkpoint: decoded), isTrue);
    expect(may(marker(2000, 'new', .2), checkpoint: decoded), isTrue);
    expect(may(marker(500, 'oldest', .9), checkpoint: decoded), isFalse);
    expect(may(marker(1000, 'other', .9), checkpoint: decoded), isFalse);
  });

  test('first ambiguity and stale local identity require explicit consent', () {
    expect(may(old, local: null), isTrue);
    expect(may(old), isFalse);
    expect(may(old, local: 'epub-v1:3', checkpoint: baseline), isFalse);
    expect(may(old, checkpoint: baseline, epoch: doc), isFalse);
    expect(may(old, checkpoint: baseline, document: token), isFalse);
    expect(KoSyncResumeBaseline.decode('{}'), isNull);
    final noStamp = (
      status: KoSyncPreviewStatus.found,
      pointer: 'old',
      fraction: .8,
      updatedAt: null,
    );
    expect(may(noStamp, local: null), isFalse);
  });
}
