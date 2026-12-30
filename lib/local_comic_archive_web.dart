import 'local_comic_archive_backing.dart';

Future<ComicArchiveBacking?> stagePlatformComicArchive({
  required int fileSize,
  required Stream<List<int>> stream,
  required bool Function() current,
  void Function(int, int)? progress,
}) async => null;
