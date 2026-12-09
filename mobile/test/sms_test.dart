import 'dart:convert';

import 'package:fitness_formulasi/app.dart';
import 'package:fitness_formulasi/core/api_client.dart';
import 'package:fitness_formulasi/core/token_storage.dart';
import 'package:fitness_formulasi/data/models.dart';
import 'package:fitness_formulasi/data/nutrition_repository.dart';
import 'package:fitness_formulasi/data/repositories.dart';
import 'package:fitness_formulasi/l10n/gen/app_localizations.dart';
import 'package:fitness_formulasi/state/locale_controller.dart';
import 'package:fitness_formulasi/state/login_history.dart';
import 'package:fitness_formulasi/state/session.dart';
import 'package:fitness_formulasi/ui/auth/login_screen.dart';
import 'package:fitness_formulasi/ui/auth/sms_code_screens.dart';
import 'package:fitness_formulasi/ui/client/client_shell.dart';
import 'package:fitness_formulasi/ui/client/profile_screen.dart';
import 'package:fitness_formulasi/ui/theme.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import 'fake_backend.dart';
import 'screen_harness.dart';

BuildContext context(WidgetTester tester) => tester.element(find.byType(ClientShell));

/// Signed-out app on an iPhone-sized screen against [backend].
Future<SessionController> pumpSignedOut(WidgetTester tester, FakeBackend backend) async {
  final api = ApiClient(baseUrl: 'http://test', tokens: MemoryTokenStorage(), httpClient: backend.client);
  final session = SessionController(AuthRepository(api), api);
  tester.view.physicalSize = const Size(1179, 2556);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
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
  await settle(tester);
  return session;
}

/// One [OtpCodeScreen] on its own.
Future<void> pumpOtp(
  WidgetTester tester, {
  required Future<OtpSent> Function(CodeChannel) resend,
  required Future<void> Function(String) onCode,
  int resendIn = 60,
  CodeChannel channel = CodeChannel.sms,
  List<CodeChannel> channels = const [CodeChannel.sms],
  bool smsFallback = false,
}) async {
  tester.view.physicalSize = const Size(1179, 2556);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildDarkTheme(),
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru'), Locale('uz')],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: OtpCodeScreen(
        phone: '+998901234567',
        sent: OtpSent(expiresInSeconds: 300, resendInSeconds: resendIn, channel: channel),
        resend: resend,
        onCode: onCode,
        channels: channels,
        smsFallback: smsFallback,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> enterCode(WidgetTester tester, String code) async {
  await tester.enterText(find.byKey(const Key('otp-code')), code);
  await settle(tester);
}

Future<void> enterPhone(WidgetTester tester, String local) async {
  await tester.enterText(find.byKey(const Key('sms-phone')), local);
  await tester.pump();
  await tester.tap(find.byKey(const Key('sms-get-code')));
  await settle(tester);
}

void main() {
  setUp(() {
    LoginHistory.lastLogin = () async => null;
    LoginHistory.biometricsAvailable = () async => false;
    PackageInfo.setMockInitialValues(
      appName: 'Fitness Formula',
      packageName: 'uz.ff',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  group('code screen', () {
    testWidgets('counts down, then offers a new code; the server can extend the wait', (tester) async {
      var resent = 0;
      await pumpOtp(
        tester,
        resendIn: 3,
        resend: (_) async {
          resent++;
          if (resent == 2) throw ApiException(429, 'otp_resend_too_soon', '', const {}, 42);
          return const OtpSent(expiresInSeconds: 300, resendInSeconds: 60);
        },
        onCode: (_) async {},
      );

      expect(find.text('Мы отправили код на +998 90 123 45 67'), findsOneWidget);
      expect(find.text('Отправить код повторно через 0:03'), findsOneWidget);
      expect(find.byKey(const Key('otp-resend')), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Отправить код повторно через 0:02'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('otp-resend-timer')), findsNothing);

      await tester.tap(find.byKey(const Key('otp-resend')));
      await tester.pumpAndSettle();
      expect(resent, 1);
      expect(find.text('Новый код отправлен'), findsOneWidget);
      expect(find.text('Отправить код повторно через 1:00'), findsOneWidget);

      await tester.pump(const Duration(seconds: 60));
      await tester.tap(find.byKey(const Key('otp-resend')));
      await tester.pumpAndSettle();
      expect(resent, 2);
      expect(find.text('Отправить код повторно через 0:42'), findsOneWidget, reason: 'retryAfter from the server');
      expect(find.byKey(const Key('sms-error')), findsNothing);
    });

    testWidgets('six digits submit by themselves; each server error is explained', (tester) async {
      final errors = ['invalid_code', 'code_expired', 'code_attempts_exceeded', 'otp_locked', 'sms_not_configured'];
      final submitted = <String>[];
      await pumpOtp(
        tester,
        resend: (_) async => const OtpSent(expiresInSeconds: 300, resendInSeconds: 60),
        onCode: (code) async {
          submitted.add(code);
          throw ApiException(400, errors[submitted.length - 1], '');
        },
      );

      await tester.enterText(find.byKey(const Key('otp-code')), '12a3');
      await tester.pump();
      expect(find.text('123'), findsOneWidget, reason: 'digits only');
      expect(submitted, isEmpty);

      const texts = [
        'Неверный код',
        'Срок действия кода истёк. Запросите новый.',
        'Слишком много неверных попыток. Запросите новый код.',
        'Слишком много неверных кодов. Попробуйте через час.',
        'SMS сейчас недоступны. Попробуйте позже или обратитесь на ресепшн.',
      ];
      for (var i = 0; i < texts.length; i++) {
        await enterCode(tester, '12345$i');
        expect(find.text(texts[i]), findsOneWidget);
      }
      expect(submitted, ['123450', '123451', '123452', '123453', '123454']);

      await tester.enterText(find.byKey(const Key('otp-code')), '1234567');
      await tester.pump();
      expect(find.text('123456'), findsOneWidget, reason: 'six digits at most');
    });
  });

  group('sign-in screens', () {
    testWidgets('without SMS: no code sign-in, and «forgot password» sends to the reception desk', (tester) async {
      final backend = FakeBackend();
      await pumpSignedOut(tester, backend);
      expect(find.byKey(const Key('login-by-code')), findsNothing);
      await tester.tap(find.byKey(const Key('forgot-password')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('forgot-password-sheet')), findsOneWidget);
      expect(backend.otpRequests, isEmpty);
    });

    testWidgets('sign-in by code: number, code, signed in', (tester) async {
      final backend = FakeBackend()..smsOptions = FakeBackend.smsOn();
      final session = await pumpSignedOut(tester, backend);

      await tester.tap(find.byKey(const Key('login-by-code')));
      await tester.pumpAndSettle();
      expect(find.text('Вход по коду'), findsOneWidget);
      await enterPhone(tester, '90 123 45 67');
      expect(backend.otpRequests.single, {
        'phone': '+998901234567',
        'purpose': 'Login',
        'language': 'ru',
        'channel': 'Sms',
      });
      expect(find.byType(OtpCodeScreen), findsOneWidget);

      await enterCode(tester, '000000');
      expect(find.text('Неверный код'), findsOneWidget);
      await enterCode(tester, '123456');
      expect(session.status, SessionStatus.signedIn);
      expect(find.byType(OtpCodeScreen), findsNothing);
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.byType(ClientShell), findsOneWidget);
    });

    testWidgets('a refused code request is shown on the number screen', (tester) async {
      final backend = FakeBackend()
        ..smsOptions = FakeBackend.smsOn()
        ..nextOtpError = (429, 'otp_limit_phone', 3600);
      await pumpSignedOut(tester, backend);
      await tester.tap(find.byKey(const Key('login-by-code')));
      await tester.pumpAndSettle();
      await enterPhone(tester, '90 123 45 67');
      expect(find.text('Слишком много кодов на этот номер. Попробуйте через час.'), findsOneWidget);
      expect(find.byType(OtpCodeScreen), findsNothing);
    });

    testWidgets('password reset by code: a wrong code goes back to the code screen, the right one signs in', (
      tester,
    ) async {
      final backend = FakeBackend()..smsOptions = FakeBackend.smsOn(loginByCode: false);
      final session = await pumpSignedOut(tester, backend);
      expect(find.byKey(const Key('login-by-code')), findsNothing);

      await tester.tap(find.byKey(const Key('forgot-password')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('forgot-password-sheet')), findsNothing);
      await enterPhone(tester, '90 123 45 67');
      expect(backend.otpRequests.single['purpose'], 'PasswordReset');

      await enterCode(tester, '999999');
      expect(find.text('Новый пароль'), findsWidgets);
      await tester.enterText(find.byKey(const Key('new-password')), 'short');
      await tester.enterText(find.byKey(const Key('new-password-confirm')), 'short');
      await tester.tap(find.byKey(const Key('new-password-submit')));
      await tester.pump();
      expect(find.text('Минимум 8 символов, буквы и цифры'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('new-password')), 'NewSecret45');
      await tester.enterText(find.byKey(const Key('new-password-confirm')), 'NewSecret45');
      await tester.tap(find.byKey(const Key('new-password-submit')));
      await settle(tester);
      // The server refused the code: back on the code screen with the reason.
      expect(find.byType(OtpCodeScreen), findsOneWidget);
      expect(find.text('Неверный код'), findsOneWidget);

      await enterCode(tester, '123456');
      await tester.enterText(find.byKey(const Key('new-password')), 'NewSecret45');
      await tester.enterText(find.byKey(const Key('new-password-confirm')), 'NewSecret45');
      await tester.tap(find.byKey(const Key('new-password-submit')));
      await settle(tester);
      expect(backend.password, 'NewSecret45');
      expect(session.status, SessionStatus.signedIn);
      expect(find.byType(ClientShell), findsOneWidget);
    });

    testWidgets('registration with a code when the club asks for it', (tester) async {
      final backend = FakeBackend()..smsOptions = FakeBackend.smsOn(registrationRequiresCode: true);
      final session = await pumpSignedOut(tester, backend);
      await tester.tap(find.byKey(const Key('open-register')));
      await settle(tester);
      expect(find.text('На номер придёт SMS с кодом подтверждения.'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextFormField, 'Имя'), 'Aziz');
      await tester.enterText(find.widgetWithText(TextFormField, 'Фамилия'), 'Karimov');
      await tester.enterText(find.widgetWithText(TextFormField, 'Номер телефона'), '+998 93 111 22 33');
      await tester.enterText(find.widgetWithText(TextFormField, 'Пароль'), 'Secret123');
      await tester.enterText(find.widgetWithText(TextFormField, 'Повторите пароль'), 'Secret123');
      await tester.ensureVisible(find.text('Зарегистрироваться'));
      await tester.tap(find.text('Зарегистрироваться'));
      await settle(tester);

      expect(backend.otpRequests.single, {
        'phone': '+998931112233',
        'purpose': 'Registration',
        'language': 'ru',
        'channel': 'Sms',
      });
      expect(backend.registered, isNull, reason: 'no account before the code');
      await enterCode(tester, '123456');
      expect(backend.registered!['code'], '123456');
      expect(backend.registered!['language'], 'ru');
      expect(session.user!.phoneConfirmed, isTrue);
      expect(find.byType(ClientShell), findsOneWidget);
    });

    testWidgets('registration without the requirement sends the language and no code', (tester) async {
      final backend = FakeBackend();
      await pumpSignedOut(tester, backend);
      await tester.tap(find.byKey(const Key('open-register')));
      await settle(tester);
      expect(find.text('Подтверждение номера по SMS появится в следующем обновлении.'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextFormField, 'Имя'), 'Aziz');
      await tester.enterText(find.widgetWithText(TextFormField, 'Фамилия'), 'Karimov');
      await tester.enterText(find.widgetWithText(TextFormField, 'Номер телефона'), '+998 93 111 22 33');
      await tester.enterText(find.widgetWithText(TextFormField, 'Пароль'), 'Secret123');
      await tester.enterText(find.widgetWithText(TextFormField, 'Повторите пароль'), 'Secret123');
      await tester.ensureVisible(find.text('Зарегистрироваться'));
      await tester.tap(find.text('Зарегистрироваться'));
      await settle(tester);
      expect(backend.otpRequests, isEmpty);
      expect(backend.registered!.containsKey('code'), isFalse);
      expect(backend.registered!['language'], 'ru');
    });
  });

  group('profile', () {
    const screen = Scaffold(body: ProfileScreen());

    FakeBackend backend({bool sms = true}) {
      final b = FakeBackend();
      if (sms) b.smsOptions = FakeBackend.smsOn();
      b.routes['/api/me/profile'] = (_) => {
        ...profileJson(withTrainer: false),
        'phone': b.userPhone,
        'phoneConfirmed': b.phoneConfirmed,
        'memberSince': '2026-04-02T10:00:00Z',
      };
      return b;
    }

    testWidgets('without SMS nothing SMS-related is offered', (tester) async {
      await pumpScreen(tester, screen, backend: backend(sms: false));
      expect(find.byKey(const Key('confirm-phone')), findsNothing);
      expect(find.byKey(const Key('change-phone')), findsNothing);
      expect(find.text('SMS-уведомления'), findsNothing);
      expect(find.text('Номер меняется через администратора клуба'), findsOneWidget);
    });

    testWidgets('confirming the number', (tester) async {
      final b = backend();
      await pumpScreen(tester, screen, backend: b);
      expect(find.text('Не подтверждён'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm-phone')));
      await settle(tester);
      expect(find.text('Подтверждение номера'), findsOneWidget);
      await enterCode(tester, '123456');
      expect(b.phoneConfirmed, isTrue);
      expect(find.byType(OtpCodeScreen), findsNothing);
      expect(find.text('Номер подтверждён'), findsOneWidget);
      expect(find.text('Подтверждён'), findsOneWidget);
      expect(find.byKey(const Key('confirm-phone')), findsNothing);
    });

    testWidgets('changing the number: code to the new number, new tokens, the new number shown', (tester) async {
      final b = backend();
      await pumpScreen(tester, screen, backend: b);
      await tester.tap(find.byKey(const Key('change-phone')));
      await settle(tester);
      await enterPhone(tester, '90 123 45 67');
      expect(find.text('Это ваш текущий номер.'), findsOneWidget);

      await enterPhone(tester, '93 111 22 33');
      expect(b.otpRequests.last, {'phone': '+998931112233', 'language': 'ru', 'channel': 'Sms'});
      await enterCode(tester, '123456');
      expect(b.accessToken, 'access-4');
      expect(find.byType(OtpCodeScreen), findsNothing);
      expect(find.text('Номер изменён'), findsOneWidget);
      expect(find.text('+998 93 111 22 33'), findsOneWidget);
      // Later calls use the new token (the old one ended with the change).
      expect(b.requests.last.headers['Authorization'], 'Bearer access-4');
    });

    testWidgets('SMS choices: reminders and a separate consent to promotions', (tester) async {
      final b = backend();
      await pumpScreen(tester, screen, backend: b);
      await tester.scrollUntilVisible(find.byKey(const Key('sms-marketing')), 300);
      await tester.ensureVisible(find.text('SMS-уведомления'));
      await tester.pumpAndSettle();
      expect(find.text('SMS-уведомления'), findsOneWidget);
      expect(find.text('Только с вашего согласия. Отказаться можно в любой момент.'), findsOneWidget);
      expect(tester.widget<CupertinoSwitch>(find.byKey(const Key('sms-reminders'))).value, isTrue);
      expect(tester.widget<CupertinoSwitch>(find.byKey(const Key('sms-marketing'))).value, isFalse);

      await tester.tap(find.byKey(const Key('sms-marketing')));
      await settle(tester);
      final put = b.requests.lastWhere((r) => r.method == 'PUT' && r.url.path == '/api/me/sms-preferences');
      expect(jsonDecode(put.body), {'remindersAllowed': true, 'marketingAllowed': true, 'language': 'ru'});
      expect(tester.widget<CupertinoSwitch>(find.byKey(const Key('sms-marketing'))).value, isTrue);

      // A failed save goes back and says why.
      b.smsPreferencesFail = true;
      await tester.tap(find.byKey(const Key('sms-reminders')));
      await settle(tester);
      expect(tester.widget<CupertinoSwitch>(find.byKey(const Key('sms-reminders'))).value, isTrue);
    });
  });

  testWidgets('the club requires a confirmed number: after sign-in only the confirmation, then the app', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..smsOptions = FakeBackend.smsOn()
      ..phoneConfirmationAtLogin = true;
    final session = await pumpSignedOut(tester, backend);
    await tester.enterText(find.byKey(const Key('login-phone')), '90 123 45 67');
    await tester.enterText(find.byKey(const Key('login-password')), 'Secret123');
    await tester.pump();
    await tester.tap(find.byKey(const Key('login-submit')));
    await settle(tester);

    expect(find.byType(PhoneConfirmGateScreen), findsOneWidget);
    expect(find.byType(ClientShell), findsNothing);
    expect(find.text('Подтвердите номер'), findsOneWidget);
    expect(find.textContaining('+998 90 123 45 67'), findsOneWidget);

    await tester.tap(find.byKey(const Key('phone-gate-send')));
    await settle(tester);
    expect(find.byType(OtpCodeScreen), findsOneWidget);
    await enterCode(tester, '000000');
    expect(find.text('Неверный код'), findsOneWidget);
    await enterCode(tester, '123456');

    expect(backend.phoneConfirmed, isTrue);
    expect(session.user!.phoneConfirmationRequired, isFalse);
    expect(find.byType(PhoneConfirmGateScreen), findsNothing);
    expect(find.byType(OtpCodeScreen), findsNothing);
    expect(find.byType(ClientShell), findsOneWidget);
  });

  testWidgets('the confirmation screen lets a user with a wrong number sign out', (tester) async {
    final backend = FakeBackend()
      ..smsOptions = FakeBackend.smsOn()
      ..phoneConfirmationAtLogin = true;
    final session = await pumpSignedOut(tester, backend);
    await tester.enterText(find.byKey(const Key('login-phone')), '90 123 45 67');
    await tester.enterText(find.byKey(const Key('login-password')), 'Secret123');
    await tester.pump();
    await tester.tap(find.byKey(const Key('login-submit')));
    await settle(tester);
    expect(find.byKey(const Key('phone-gate-change')), findsOneWidget);
    await tester.tap(find.byKey(const Key('phone-gate-logout')));
    await settle(tester);
    expect(session.status, SessionStatus.signedOut);
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('switched on while the app is open: the next refused request brings the confirmation', (tester) async {
    final backend = FakeBackend()..smsOptions = FakeBackend.smsOn();
    final session = await pumpSignedOut(tester, backend);
    await tester.enterText(find.byKey(const Key('login-phone')), '90 123 45 67');
    await tester.enterText(find.byKey(const Key('login-password')), 'Secret123');
    await tester.pump();
    await tester.tap(find.byKey(const Key('login-submit')));
    await settle(tester);
    expect(find.byType(ClientShell), findsOneWidget);

    backend.phoneConfirmationAtLogin = true;
    await tester.runAsync(() async {
      try {
        await session.smsPreferences(); // allowed: no change
        await context(tester).read<ClientRepository>().profile();
      } on ApiException catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await settle(tester);
    expect(find.byType(PhoneConfirmGateScreen), findsOneWidget);
  });

  testWidgets('the SMS language follows the app language while signed in', (tester) async {
    final backend = FakeBackend();
    final session = await pumpSignedOut(tester, backend);
    await tester.runAsync(() => session.syncSmsLanguage('uz'));
    expect(backend.requests.where((r) => r.url.path == '/api/me/sms-preferences'), isEmpty, reason: 'signed out');

    await tester.runAsync(() => session.login('+998901234567', 'Secret123'));
    await tester.runAsync(() => session.syncSmsLanguage('uz'));
    final put = backend.requests.lastWhere((r) => r.method == 'PUT' && r.url.path == '/api/me/sms-preferences');
    expect(jsonDecode(put.body)['language'], 'uz');
    final puts = backend.requests.where((r) => r.method == 'PUT').length;
    await tester.runAsync(() => session.syncSmsLanguage('uz'));
    expect(backend.requests.where((r) => r.method == 'PUT').length, puts, reason: 'already uz: nothing sent');
  });

  group('codes in Telegram', () {
    testWidgets('the code screen says Telegram, explains the SMS fallback and switches to SMS and back', (
      tester,
    ) async {
      final asked = <CodeChannel>[];
      await pumpOtp(
        tester,
        resendIn: 1,
        channel: CodeChannel.telegram,
        channels: const [CodeChannel.telegram, CodeChannel.sms],
        smsFallback: true,
        resend: (c) async {
          asked.add(c);
          return OtpSent(expiresInSeconds: 300, resendInSeconds: 2, channel: c);
        },
        onCode: (_) async {},
      );
      expect(find.text('Введите код из Telegram'), findsOneWidget);
      expect(find.text('Мы отправили код в Telegram на +998 90 123 45 67'), findsOneWidget);
      expect(find.text('Если у номера нет Telegram, код придёт по SMS.'), findsOneWidget);
      expect(find.byKey(const Key('otp-switch-channel')), findsNothing, reason: 'not during the countdown');

      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Получить код по SMS'), findsOneWidget);
      await tester.tap(find.byKey(const Key('otp-switch-channel')));
      await tester.pumpAndSettle();
      expect(asked, [CodeChannel.sms]);
      expect(find.text('Введите код из SMS'), findsOneWidget);
      expect(find.text('Мы отправили код на +998 90 123 45 67'), findsOneWidget);
      expect(find.byKey(const Key('otp-telegram-fallback')), findsNothing);

      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Получить код в Telegram'), findsOneWidget);
      await tester.tap(find.byKey(const Key('otp-resend')));
      await tester.pumpAndSettle();
      expect(asked, [CodeChannel.sms, CodeChannel.sms], reason: '«again» keeps the channel');
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('sign-in by code: Telegram or SMS on the number screen, the request says which', (tester) async {
      final backend = FakeBackend()
        ..smsOptions = FakeBackend.smsOn(channels: ['Telegram', 'Sms'], telegramSmsFallback: true);
      final session = await pumpSignedOut(tester, backend);
      expect(find.text('Войти по коду'), findsOneWidget);

      await tester.tap(find.byKey(const Key('login-by-code')));
      await tester.pumpAndSettle();
      expect(find.text('Получить код в Telegram'), findsOneWidget);
      expect(find.byKey(const Key('sms-get-code-sms')), findsOneWidget);

      await enterPhone(tester, '90 123 45 67');
      expect(backend.otpRequests.single['channel'], 'Telegram');
      expect(find.text('Введите код из Telegram'), findsOneWidget);
      expect(find.byKey(const Key('otp-telegram-fallback')), findsOneWidget);
      await enterCode(tester, '123456');
      expect(session.status, SessionStatus.signedIn);
      expect(find.byType(ClientShell), findsOneWidget);
    });

    testWidgets('the SMS button on the number screen asks for an SMS', (tester) async {
      final backend = FakeBackend()..smsOptions = FakeBackend.smsOn(channels: ['Telegram', 'Sms']);
      await pumpSignedOut(tester, backend);
      await tester.tap(find.byKey(const Key('login-by-code')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sms-phone')), '90 123 45 67');
      await tester.pump();
      await tester.tap(find.byKey(const Key('sms-get-code-sms')));
      await settle(tester);
      expect(backend.otpRequests.single['channel'], 'Sms');
      expect(find.text('Введите код из SMS'), findsOneWidget);
      expect(find.byKey(const Key('otp-telegram-fallback')), findsNothing);
    });

    testWidgets('only Telegram: one button, and registration says the code comes to Telegram', (tester) async {
      final backend = FakeBackend()
        ..smsOptions = FakeBackend.smsOn(registrationRequiresCode: true, channels: ['Telegram']);
      await pumpSignedOut(tester, backend);
      expect(find.text('Войти по коду из Telegram'), findsOneWidget);
      await tester.tap(find.byKey(const Key('open-register')));
      await settle(tester);
      expect(find.text('Код подтверждения придёт в Telegram.'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextFormField, 'Имя'), 'Aziz');
      await tester.enterText(find.widgetWithText(TextFormField, 'Фамилия'), 'Karimov');
      await tester.enterText(find.widgetWithText(TextFormField, 'Номер телефона'), '+998 93 111 22 33');
      await tester.enterText(find.widgetWithText(TextFormField, 'Пароль'), 'Secret123');
      await tester.enterText(find.widgetWithText(TextFormField, 'Повторите пароль'), 'Secret123');
      await tester.ensureVisible(find.text('Зарегистрироваться'));
      await tester.tap(find.text('Зарегистрироваться'));
      await settle(tester);
      expect(backend.otpRequests.single['channel'], 'Telegram');
      expect(find.text('Введите код из Telegram'), findsOneWidget);
      expect(find.byKey(const Key('otp-switch-channel')), findsNothing, reason: 'no SMS to switch to');
    });

    testWidgets('the confirmation at sign-in sends the code to Telegram first', (tester) async {
      final backend = FakeBackend()
        ..smsOptions = FakeBackend.smsOn(channels: ['Telegram', 'Sms'])
        ..phoneConfirmationAtLogin = true;
      await pumpSignedOut(tester, backend);
      await tester.enterText(find.byKey(const Key('login-phone')), '90 123 45 67');
      await tester.enterText(find.byKey(const Key('login-password')), 'Secret123');
      await tester.pump();
      await tester.tap(find.byKey(const Key('login-submit')));
      await settle(tester);
      expect(find.textContaining('пришлём код в Telegram или по SMS'), findsOneWidget);

      await tester.tap(find.byKey(const Key('phone-gate-send')));
      await settle(tester);
      expect(backend.otpRequests.single, {'channel': 'Telegram'});
      expect(find.text('Подтверждение номера'), findsOneWidget);
      expect(find.text('Мы отправили код в Telegram на +998 90 123 45 67'), findsOneWidget);
      await enterCode(tester, '123456');
      expect(backend.phoneConfirmed, isTrue);
      expect(find.byType(ClientShell), findsOneWidget);
    });
  });
}
