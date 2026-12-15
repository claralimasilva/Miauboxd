import 'package:http/http.dart' as http;

/// Shared transport for private integrations. No caching, automatic retries,
/// or logging of URLs, credentials, or response bodies.
class IntegrationHttp {
  const IntegrationHttp(this.client, this.limit);

  final http.Client client;
  final Duration limit;

  Future<http.Response> get(Uri uri, {Map<String, String>? headers}) =>
      client.get(uri, headers: headers).timeout(limit);

  Future<http.Response> post(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) => client.post(uri, headers: headers, body: body).timeout(limit);

  Future<http.Response> patch(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) => client.patch(uri, headers: headers, body: body).timeout(limit);

  Future<http.Response> delete(Uri uri, {Map<String, String>? headers}) =>
      client.delete(uri, headers: headers).timeout(limit);

  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      client.send(request).timeout(limit);

  Future<http.Response> read(http.StreamedResponse response) =>
      http.Response.fromStream(response).timeout(limit);
}
