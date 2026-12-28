import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';
import 'library_store.dart';
import 'local_review_media.dart';

/// Persistence boundary. The legacy backend is used only when no database
/// was injected; a failed SQLite write never falls back to preferences.
class LibraryRepository {
  const LibraryRepository(this.prefs, {this.store});

  final SharedPreferences prefs;
  final LibraryStore? store;

  List<MediaEntry> initialEntries(List<MediaEntry>? snapshot) =>
      snapshot ??
      decodeLibrary(prefs.getString(LibraryStore.legacyKey) ?? '[]');

  Future<bool> save(
    List<MediaEntry> entries, {
    bool replaceLocalMedia = false,
  }) =>
      store?.save(entries, replaceLocalMedia: replaceLocalMedia) ??
      prefs.setString(LibraryStore.legacyKey, encodeLibrary(entries));

  Future<bool> saveEntry(
    List<MediaEntry> entries,
    int index,
    MediaEntry next, {
    LocalReviewMediaChange? media,
  }) async {
    if (index < 0 || index >= entries.length || entries[index].id != next.id) {
      return false;
    }
    final database = store;
    if (database != null) return database.saveEntry(next, media: media);
    if (media != null) return false;
    final updated = [...entries]..[index] = next;
    return save(updated);
  }
}
