import 'package:http/http.dart' as http;

/// Keeps a user signed in when the auth server is only busy.
///
/// Supabase limits token refreshes per address, and a mobile network or a
/// center's Wi-Fi puts thousands of phones behind one. The auth library signs
/// the user out on such a refusal (429) but tries again later on a 503, so the
/// first is handed to it as the second.
class PatientClient extends http.BaseClient {
  new([http.Client? inner]) : _inner = inner ?? http.Client();

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    if (response.statusCode != 429 ||
        !request.url.path.endsWith('/auth/v1/token')) {
      return response;
    }
    return http.StreamedResponse(
      response.stream,
      503,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
