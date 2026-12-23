import 'package:centers_app/core/supabase/patient_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  PatientClient busy() => PatientClient(
    MockClient((_) async => http.Response('{"msg":"slow down"}', 429)),
  );

  test('only a refused refresh becomes "try again later"', () async {
    final client = busy();
    final refresh = await client.post(
      Uri.parse('https://x.test/auth/v1/token?grant_type=refresh_token'),
    );
    expect(refresh.statusCode, 503);
    expect(refresh.body, contains('slow down'));
    final other = await client.get(Uri.parse('https://x.test/rest/v1/a'));
    expect(other.statusCode, 429);
  });

  test('the auth library then does not call the session dead', () async {
    final auth = GoTrueClient(
      url: 'https://x.test/auth/v1',
      httpClient: busy(),
      autoRefreshToken: false,
    );
    await expectLater(
      auth.setSession('some-refresh-token'),
      throwsA(isA<AuthRetryableFetchException>()),
    );
  });
}
