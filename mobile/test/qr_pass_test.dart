import 'dart:async';

import 'package:fitness_formulasi/core/api_client.dart';
import 'package:fitness_formulasi/core/token_storage.dart';
import 'package:fitness_formulasi/data/repositories.dart';
import 'package:fitness_formulasi/l10n/gen/app_localizations.dart';
import 'package:fitness_formulasi/ui/client/qr_pass_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'fake_backend.dart';

/// The pass endpoint answers only when the test releases it: a slow club Wi-Fi.
class _SlowPass extends FakeBackend {
  final pending = <Completer<void>>[];
  int passCalls = 0;

  @override
  MockClient get client {
    final inner = super.client;
    return MockClient((req) async {
      if (req.url.path == '/api/me/pass') {
        passCalls++;
        final release = Completer<void>();
        pending.add(release);
        await release.future;
      }
      final copy = http.Request(req.method, req.url)
        ..headers.addAll(req.headers)
        ..bodyBytes = req.bodyBytes;
      return http.Response.fromStream(await inner.send(copy));
    });
  }
}

/// Lets the mock HTTP futures run on the real clock; the fake clock moves only by explicit pumps
/// (the screen harness settles for long enough to hit the request timeout, which this test must not).
Future<void> _realTick(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pump();
}

void main() {
  testWidgets('QR pass polling waits for a slow answer instead of piling up requests', (tester) async {
    final b = _SlowPass()..loggedIn = true;
    final tokens = MemoryTokenStorage();
    await tokens.save(b.accessToken, 'refresh-1');
    final api = ApiClient(baseUrl: 'http://test', tokens: tokens, httpClient: b.client);
    await tester.pumpWidget(
      Provider.value(
        value: ClientRepository(api),
        child: const MaterialApp(
          locale: Locale('ru'),
          supportedLocales: [Locale('ru'), Locale('uz')],
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Scaffold(body: QrPassSheet()),
        ),
      ),
    );
    await _realTick(tester);
    expect(b.passCalls, 1);

    // Several poll periods pass while the first request is still on its way: no second request.
    for (var i = 0; i < 4; i++) {
      await tester.pump(QrPassSheet.pollEvery);
      await _realTick(tester);
    }
    expect(b.passCalls, 1);

    b.pending.single.complete();
    await _realTick(tester);
    await _realTick(tester);
    expect(find.byKey(const Key('qr-pass')), findsOneWidget);

    // The answer arrived: polling goes on.
    await tester.pump(QrPassSheet.pollEvery);
    await _realTick(tester);
    expect(b.passCalls, 2);
    b.pending.last.complete();
    await _realTick(tester);
    await tester.pumpWidget(const SizedBox()); // stops the timers
  });
}
