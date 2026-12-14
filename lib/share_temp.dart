import 'dart:io';

Future<void> pruneShareImages(Directory directory, {DateTime? now}) async {
  final cutoff = (now ?? DateTime.now()).subtract(const Duration(days: 2));
  final pattern = RegExp(r'^miauboxd-(?:retrospectiva-)?[0-9]+[.]png$');
  try {
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File || !pattern.hasMatch(entity.uri.pathSegments.last)) {
        continue;
      }
      try {
        if ((await entity.lastModified()).isBefore(cutoff)) {
          await entity.delete();
        }
      } catch (_) {
        // Temporary cleanup must not block sharing.
      }
    }
  } catch (_) {
    // Temporary storage may be unavailable.
  }
}
