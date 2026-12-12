import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/media_progress.dart';

void main() {
  test('advances without exceeding total', () {
    final progress = MediaProgress(total: 2, watched: 1).advance();
    expect(progress.completed, isTrue);
    expect(progress.fraction, 1);
    expect(progress.advance().watched, 2);
  });

  test('undo never becomes negative', () {
    expect(MediaProgress(total: 2).undo().watched, 0);
    expect(MediaProgress(total: 2, watched: 2).undo().completed, isFalse);
  });

  test('unknown total is not completed', () {
    final progress = MediaProgress(total: 0);
    expect(progress.fraction, 0);
    expect(progress.completed, isFalse);
  });

  test('rejects invalid progress', () {
    expect(() => MediaProgress(total: -1), throwsArgumentError);
    expect(() => MediaProgress(total: 1, watched: 2), throwsArgumentError);
    expect(() => MediaProgress(total: 1, watched: -1), throwsArgumentError);
  });
}
