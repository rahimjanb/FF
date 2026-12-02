import 'package:fitness_formulasi/core/api_client.dart';
import 'package:fitness_formulasi/core/token_storage.dart';
import 'package:fitness_formulasi/data/repositories.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_backend.dart';

void main() {
  late FakeBackend backend;
  late MemoryTokenStorage tokens;
  late ApiClient api;

  setUp(() {
    backend = FakeBackend();
    tokens = MemoryTokenStorage();
    api = ApiClient(baseUrl: 'http://test', tokens: tokens, httpClient: backend.client);
  });

  test('login stores tokens and returns the user', () async {
    final user = await AuthRepository(api).login('+998901234567', 'Secret123');
    expect(user.role, 'Client');
    expect(await tokens.accessToken(), 'access-1');
    expect(await tokens.refreshToken(), 'refresh-1');
  });

  test('backend error codes are surfaced as ApiException', () async {
    expect(
      () => AuthRepository(api).login('+998901234567', 'wrong'),
      throwsA(
        isA<ApiException>().having((e) => e.code, 'code', 'invalid_credentials').having((e) => e.status, 'status', 401),
      ),
    );
  });

  test('expired access token is refreshed once and the request retried', () async {
    await AuthRepository(api).login('+998901234567', 'Secret123');
    backend.expireNextAccess = true;
    final dashboard = await ClientRepository(api).dashboard();
    expect(dashboard.firstName, 'Aziz');
    expect(await tokens.accessToken(), 'access-2');
    expect(backend.requests.where((r) => r.url.path == '/api/auth/refresh').length, 1);
  });

  test('failed refresh clears tokens and signals session end', () async {
    var expired = false;
    api.onSessionExpired = () => expired = true;
    await tokens.save('stale', 'revoked');
    await expectLater(ClientRepository(api).dashboard(), throwsA(isA<ApiException>()));
    expect(expired, isTrue);
    expect(await tokens.refreshToken(), isNull);
  });

  test('session restore with an expired access token refreshes it instead of signing out', () async {
    // The app is reopened after the 15-minute access token has expired: /api/auth/me must refresh like any call.
    await AuthRepository(api).login('+998901234567', 'Secret123');
    backend.expireNextAccess = true;
    var expired = false;
    api.onSessionExpired = () => expired = true;
    final user = await AuthRepository(api).me();
    expect(user.firstName, 'Aziz');
    expect(expired, isFalse);
    expect(await tokens.accessToken(), 'access-2');
    expect(backend.requests.where((r) => r.url.path == '/api/auth/refresh').length, 1);
  });

  test('change password with an expired access token refreshes and retries', () async {
    await AuthRepository(api).login('+998901234567', 'Secret123');
    backend.expireNextAccess = true;
    final user = await AuthRepository(api).changePassword('Secret123', 'NewSecret123');
    expect(user.mustChangePassword, isFalse);
    expect(backend.password, 'NewSecret123');
  });

  for (final failure in ['unreachable', '429', '503']) {
    test('refresh failing with $failure keeps the session and reports a temporary error', () async {
      await AuthRepository(api).login('+998901234567', 'Secret123');
      backend.expireNextAccess = true;
      if (failure == 'unreachable') {
        backend.refreshUnreachable = true;
      } else {
        backend.refreshStatus = int.parse(failure);
      }
      var expired = false;
      api.onSessionExpired = () => expired = true;
      await expectLater(
        ClientRepository(api).dashboard(),
        // No connection reads as a network error, 429 and 5xx keep their own codes; all of them are temporary.
        throwsA(isA<ApiException>().having((e) => e.isTransient, 'isTransient', isTrue)),
      );
      expect(expired, isFalse);
      expect(await tokens.refreshToken(), 'refresh-1');

      // The connection is back: the same session continues.
      backend.refreshUnreachable = false;
      backend.refreshStatus = null;
      backend.expireNextAccess = true;
      expect((await ClientRepository(api).dashboard()).firstName, 'Aziz');
    });
  }

  test('wrong password on sign-in does not try to refresh a token', () async {
    await expectLater(AuthRepository(api).login('+998901234567', 'wrong'), throwsA(isA<ApiException>()));
    expect(backend.requests.where((r) => r.url.path == '/api/auth/refresh'), isEmpty);
  });
}
