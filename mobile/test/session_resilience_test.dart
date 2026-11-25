// A server that is down, slow or rate limiting must never sign the user out: only a rejected refresh token ends
// the session. Covers the token refresh in ApiClient and session restore at app start.
import 'dart:convert';

import 'package:fitness_formulasi/app.dart';
import 'package:fitness_formulasi/core/api_client.dart';
import 'package:fitness_formulasi/core/token_storage.dart';
import 'package:fitness_formulasi/data/nutrition_repository.dart';
import 'package:fitness_formulasi/data/repositories.dart';
import 'package:fitness_formulasi/l10n/gen/app_localizations_ru.dart';
import 'package:fitness_formulasi/state/locale_controller.dart';
import 'package:fitness_formulasi/state/session.dart';
import 'package:fitness_formulasi/ui/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'fake_backend.dart';

/// The backend behind a switch: [down] makes every request fail like a stopped server.
class _Switchable {
  _Switchable(this.backend);
  final FakeBackend backend;
  bool down = false;

  /// Status the refresh endpoint answers with instead of the backend (e.g. 429 from the rate limiter).
  int? refreshStatus;
  String refreshBody = '';

  late final client = MockClient((req) async {
    if (down) throw http.ClientException('Connection refused');
    if (req.url.path == '/api/auth/refresh' && refreshStatus != null) {
      return http.Response(refreshBody, refreshStatus!, headers: {'content-type': 'application/problem+json'});
    }
    return forward(backend.client, req);
  });
}

/// Passes a request on to another client (a finalized request cannot be sent twice, so a copy goes).
Future<http.Response> forward(http.Client to, http.Request req) {
  final copy = http.Request(req.method, req.url)
    ..headers.addAll(req.headers)
    ..bodyBytes = req.bodyBytes;
  return to.send(copy).then(http.Response.fromStream);
}

void main() {
  late FakeBackend backend;
  late _Switchable server;
  late MemoryTokenStorage tokens;
  late ApiClient api;

  setUp(() {
    backend = FakeBackend();
    server = _Switchable(backend);
    tokens = MemoryTokenStorage();
    api = ApiClient(baseUrl: 'http://test', tokens: tokens, httpClient: server.client);
  });

  group('token refresh', () {
    test('server unreachable during refresh: network error, tokens kept, session not ended', () async {
      var expired = false;
      api.onSessionExpired = () => expired = true;
      await AuthRepository(api).login('+998901234567', 'Secret123');
      backend.expireNextAccess = true;
      // The first request reaches the server (401: access token expired), then the server goes away.
      server.refreshStatus = null;
      final original = server.client;
      api = ApiClient(
        baseUrl: 'http://test',
        tokens: tokens,
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/auth/refresh') throw http.ClientException('Connection reset');
          return forward(original, req);
        }),
      )..onSessionExpired = () => expired = true;

      await expectLater(
        ClientRepository(api).dashboard(),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'network')),
      );
      expect(expired, isFalse);
      expect(await tokens.refreshToken(), 'refresh-1');
    });

    test('rate-limited refresh (429) keeps the session and reports a friendly error', () async {
      var expired = false;
      api.onSessionExpired = () => expired = true;
      await AuthRepository(api).login('+998901234567', 'Secret123');
      backend.expireNextAccess = true;
      server.refreshStatus = 429;
      server.refreshBody = jsonEncode({'title': 'Too Many Requests', 'status': 429, 'code': 'too_many_requests'});

      final error = await ClientRepository(api).dashboard().then<Object?>((_) => null, onError: (Object e) => e);
      expect(error, isA<ApiException>().having((e) => e.code, 'code', 'too_many_requests'));
      expect(errorText(AppLocalizationsRu(), error!), 'Слишком много запросов. Подождите минуту и попробуйте снова.');
      expect(expired, isFalse);
      expect(await tokens.refreshToken(), 'refresh-1');

      // Once the limit resets, the same session works again.
      server.refreshStatus = null;
      backend.expireNextAccess = true;
      expect((await ClientRepository(api).dashboard()).firstName, 'Aziz');
    });

    test('server error during refresh (5xx) keeps the session', () async {
      var expired = false;
      api.onSessionExpired = () => expired = true;
      await AuthRepository(api).login('+998901234567', 'Secret123');
      backend.expireNextAccess = true;
      server.refreshStatus = 502;
      server.refreshBody = '<html>Bad Gateway</html>';

      await expectLater(
        ClientRepository(api).dashboard(),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'network')),
      );
      expect(expired, isFalse);
      expect(await tokens.refreshToken(), 'refresh-1');
    });

    test('a rejected refresh token still ends the session', () async {
      var expired = false;
      api.onSessionExpired = () => expired = true;
      await tokens.save('stale', 'revoked');
      await expectLater(ClientRepository(api).dashboard(), throwsA(isA<ApiException>()));
      expect(expired, isTrue);
      expect(await tokens.refreshToken(), isNull);
    });
  });

  group('session restore at app start', () {
    Future<SessionController> pumpApp(WidgetTester tester) async {
      final session = SessionController(AuthRepository(api), api);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => LocaleController()),
            ChangeNotifierProvider.value(value: session),
            Provider.value(value: ClientRepository(api)),
            Provider.value(value: TrainerRepository(api)),
            Provider.value(value: NotificationRepository(api)),
            Provider.value(value: NutritionRepository(api)),
          ],
          child: const FitnessApp(),
        ),
      );
      await tester.runAsync(session.restore);
      await tester.pumpAndSettle();
      return session;
    }

    testWidgets('server down with a saved session: retry screen, not the sign-in screen', (tester) async {
      await tester.runAsync(() => AuthRepository(api).login('+998901234567', 'Secret123'));
      server.down = true;
      final session = await pumpApp(tester);

      expect(session.status, SessionStatus.offline);
      expect(find.byKey(const Key('session-offline')), findsOneWidget);
      expect(find.text('Нет соединения с сервером'), findsOneWidget);
      expect(find.byKey(const Key('login-phone')), findsNothing);
      expect(await tester.runAsync(tokens.refreshToken), 'refresh-1');

      // The server is back: «Повторить» opens the app without signing in again.
      server.down = false;
      await tester.tap(find.text('Повторить'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      expect(session.status, SessionStatus.signedIn);
      expect(find.byKey(const Key('session-offline')), findsNothing);
    });

    testWidgets('access token expired while the app was closed: refreshed, the user stays signed in', (tester) async {
      // The access token lives 15 minutes; opening the app later must use the 30-day refresh token.
      await tester.runAsync(() => AuthRepository(api).login('+998901234567', 'Secret123'));
      backend.expireNextAccess = true;
      final session = await pumpApp(tester);

      expect(session.status, SessionStatus.signedIn);
      expect(find.byKey(const Key('login-phone')), findsNothing);
      expect(await tester.runAsync(tokens.accessToken), 'access-2');
      expect(backend.requests.where((r) => r.url.path == '/api/auth/refresh'), hasLength(1));
    });

    testWidgets('session ended by the server: the sign-in screen says why; a normal sign-out does not', (tester) async {
      await tester.runAsync(() => AuthRepository(api).login('+998901234567', 'Secret123'));
      final session = await pumpApp(tester);
      expect(session.status, SessionStatus.signedIn);

      // Password changed on another device: the access token and the refresh token are both rejected.
      backend.loggedIn = false;
      server.refreshStatus = 401;
      server.refreshBody = jsonEncode({'title': 'expired', 'status': 401, 'code': 'invalid_refresh_token'});
      await tester.runAsync(() => ClientRepository(api).dashboard().then<void>((_) {}, onError: (_) {}));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('login-phone')), findsOneWidget);
      expect(find.text('Сеанс завершён. Войдите снова.'), findsOneWidget);

      // Signing in and out again on purpose: no such message.
      ScaffoldMessenger.of(tester.element(find.byKey(const Key('login-phone')))).removeCurrentSnackBar();
      backend.loggedIn = true;
      server.refreshStatus = null;
      await tester.runAsync(() => session.login('+998901234567', 'Secret123'));
      await tester.pumpAndSettle();
      expect(session.status, SessionStatus.signedIn);
      await tester.runAsync(session.logout);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('login-phone')), findsOneWidget);
      expect(find.text('Сеанс завершён. Войдите снова.'), findsNothing);
    });

    testWidgets('server down without a saved session: the sign-in screen', (tester) async {
      server.down = true;
      final session = await pumpApp(tester);
      expect(session.status, SessionStatus.signedOut);
      expect(find.byKey(const Key('login-phone')), findsOneWidget);
    });

    testWidgets('a revoked saved session: the sign-in screen', (tester) async {
      await tester.runAsync(() => tokens.save('stale', 'revoked'));
      final session = await pumpApp(tester);
      expect(session.status, SessionStatus.signedOut);
      expect(find.byKey(const Key('login-phone')), findsOneWidget);
      expect(await tester.runAsync(tokens.refreshToken), isNull);
    });
  });
}
