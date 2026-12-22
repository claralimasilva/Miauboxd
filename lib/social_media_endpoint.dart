/// Attachment requests go only to the dedicated origin set by the build.
/// The default is intentionally off, including when there is no valid origin.
Uri? socialMediaEndpointFromOrigin(String value) {
  if (value != value.trim() || RegExp(r'[\x00-\x20\x7f\\]').hasMatch(value)) {
    return null;
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.authority.contains('@') ||
      uri.hasPort ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    return null;
  }
  final host = uri.host;
  if ((value != 'https://$host' && value != 'https://$host/') ||
      host.length > 253 ||
      !RegExp(
        r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?$',
      ).hasMatch(host)) {
    return null;
  }
  return Uri.https(host, '/functions/v1/miauboxd-social-media');
}
