const tenraiApiHost = 'api.tenrai.org';
const tenraiApiSource = 'Tenrai / MyAnimeList';
const tenraiDocsUrl = 'https://api.tenrai.org/documentation';

/// Builds a public read-only Tenrai v1 endpoint URI (drop-in replacement for
/// the retired public Jikan v4 host, preserving MAL IDs and schema).
Uri tenraiUri(String path, [Map<String, dynamic>? query]) {
  final normalized = path.startsWith('/v1/')
      ? path
      : path.startsWith('/')
      ? '/v1$path'
      : '/v1/$path';
  return Uri.https(tenraiApiHost, normalized, query);
}

/// Tenrai terms prohibit using its data for ML training / learned
/// recommendations from 2027-01-01 onward; exclude Tenrai-sourced records
/// unconditionally from local recommendation model training.
bool isTenraiSource(String source) => source.toLowerCase().contains('tenrai');

/// Preserve the original attribution while recording newly incorporated Tenrai
/// metadata in the existing serialized source field.
String withTenraiAttribution(String source) {
  if (isTenraiSource(source)) return source;
  return source.trim().isEmpty ? tenraiApiSource : '$source · $tenraiApiSource';
}
