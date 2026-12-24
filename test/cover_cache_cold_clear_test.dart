import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/cover_image_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'clearAll removes persisted thumbnail and HD caches in a cold session',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'miau_cold_cover_cache',
      );
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getTemporaryDirectory' ||
            call.method == 'getApplicationSupportDirectory') {
          return dir.path;
        }
        return null;
      });
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        if (dir.existsSync()) await dir.delete(recursive: true);
      });

      const url =
          'https://www.gutenberg.org/cache/epub/21/pg21.cover.medium.jpg';
      const name = 'cached-cover.jpg';
      final oldFiles = <File>[];
      final manifests = <File>[];
      for (final key in [
        CoverImageCache.thumbnailCacheKey,
        CoverImageCache.hdCacheKey,
      ]) {
        final image = File('${dir.path}/$key/$name');
        await image.create(recursive: true);
        await image.writeAsBytes([1, 2, 3]);
        oldFiles.add(image);
        final manifest = File('${dir.path}/$key.json');
        manifests.add(manifest);
        final repo = JsonCacheInfoRepository.withFile(manifest);
        await repo.open();
        await repo.insert(
          CacheObject(
            url,
            key: url,
            relativePath: name,
            validTill: DateTime.now().add(const Duration(days: 1)),
          ),
        );
        await repo.close();
        expect(await image.exists(), isTrue);
        expect(jsonDecode(await manifest.readAsString()), hasLength(1));
      }

      // No CoverImageCache manager has been accessed in this isolate yet.
      CoverImageCache.rememberUnavailable(
        url,
        HttpExceptionWithStatus(404, 'Not Found', uri: Uri.parse(url)),
      );
      expect(CoverImageCache.isUnavailable(url), isTrue);
      await CoverImageCache.clearAll();
      expect(CoverImageCache.isUnavailable(url), isFalse);
      for (final image in oldFiles) {
        expect(await image.exists(), isFalse);
      }
      // Disposing flushes the cache metadata; both old files and records are gone.
      await CoverImageCache.thumbnails?.dispose();
      await CoverImageCache.hd?.dispose();
      for (final manifest in manifests) {
        expect(jsonDecode(await manifest.readAsString()), isEmpty);
      }
    },
  );
}
