import 'dart:convert';

import 'package:fitness_formulasi/core/config.dart';
import 'package:fitness_formulasi/state/locale_controller.dart';
import 'package:fitness_formulasi/ui/client/profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import 'fake_backend.dart';
import 'screen_harness.dart';

void main() {
  const screen = Scaffold(body: ProfileScreen());

  setUp(
    () => PackageInfo.setMockInitialValues(
      appName: 'Fitness Formula',
      packageName: 'uz.ff',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    ),
  );

  FakeBackend backend({Map<String, dynamic> extra = const {}}) {
    final b = FakeBackend();
    var profile = {...profileJson(withTrainer: false), 'memberSince': '2026-04-02T10:00:00Z', ...extra};
    b.routes['/api/me/profile'] = (req) {
      if (req.method == 'PUT') profile = {...profile, ...jsonDecode(req.body) as Map<String, dynamic>};
      return profile;
    };
    return b;
  }

  Future<void> tapVisible(WidgetTester tester, Finder f) async {
    await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await settle(tester);
  }

  testWidgets('shows the card, real stats, read-only data and the build version', (tester) async {
    await pumpScreen(tester, screen, backend: backend());

    expect(find.text('Профиль'), findsOneWidget);
    expect(find.text('AK'), findsOneWidget); // initials on the avatar
    expect(find.text('Aziz Karimov'), findsOneWidget);
    expect(find.text('+998 90 123 45 67'), findsOneWidget);
    expect(find.text('Не подтверждён'), findsOneWidget);
    expect(find.text('Gold 30'), findsOneWidget); // current membership from the dashboard
    expect(find.text('17'), findsOneWidget); // total visits
    expect(find.text('апр. 2026'), findsOneWidget);
    expect(find.text('2 из 5 заполнено'), findsOneWidget);
    expect(find.text('Добавить'), findsOneWidget); // empty email
    expect(find.text('Не указано'), findsNWidgets(2)); // birth date and gender
    expect(find.text('Сохранить'), findsNothing); // no save button in view mode

    await tester.scrollUntilVisible(find.text('Fitness Formula · версия 1.0.0'), 300);
    expect(find.byKey(const Key('profile-logout')), findsOneWidget);
  });

  testWidgets('a confirmed phone, no membership and no join date are shown as they are', (tester) async {
    final b = backend(extra: {'phoneConfirmed': true, 'memberSince': null})
      ..routes['/api/me/dashboard'] = (_) => {
        ...FakeBackend.dashboard(),
        'currentMembership': null,
        'visits': {'thisMonth': 0, 'total': 0, 'lastVisitAt': null},
        'unreadNotifications': 0,
      };
    await pumpScreen(tester, screen, backend: b);

    expect(find.text('Подтверждён'), findsOneWidget);
    expect(find.text('Не подтверждён'), findsNothing);
    expect(find.text('—'), findsNWidgets(2)); // plan and «в клубе с»
    expect(find.text('0'), findsOneWidget);
  });

  testWidgets('editing: invalid email blocks Done, valid change is saved and shown', (tester) async {
    final b = backend();
    await pumpScreen(tester, screen, backend: b);

    await tester.tap(find.byKey(const Key('profile-email')));
    await tester.pumpAndSettle();
    expect(find.text('Редактирование'), findsOneWidget);
    Finder done() => find.byKey(const Key('profile-edit-done'));
    expect(tester.widget<TextButton>(done()).onPressed, isNull); // nothing changed yet

    await tester.enterText(find.byKey(const Key('profile-edit-email')), 'not-an-email');
    await tester.pump();
    expect(find.text('Неверный email'), findsOneWidget);
    expect(tester.widget<TextButton>(done()).onPressed, isNull);

    await tester.enterText(find.byKey(const Key('profile-edit-email')), ' aziz@example.uz ');
    await tester.pump();
    await tester.tap(done());
    await settle(tester);

    final put = b.requests.lastWhere((r) => r.method == 'PUT' && r.url.path == '/api/me/profile');
    expect(jsonDecode(put.body)['email'], 'aziz@example.uz');
    expect(find.text('Редактирование'), findsNothing);
    expect(find.text('aziz@example.uz'), findsOneWidget);
    expect(find.text('3 из 5 заполнено'), findsOneWidget);
  });

  testWidgets('clearing the email saves it as empty', (tester) async {
    final b = backend();
    await pumpScreen(tester, screen, backend: b);
    await tester.tap(find.byKey(const Key('profile-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('profile-edit-email')), 'a@b.uz');
    await tester.pump();
    await tester.tap(find.byKey(const Key('profile-edit-done')));
    await settle(tester);
    expect(find.text('a@b.uz'), findsOneWidget);

    await tester.tap(find.byKey(const Key('profile-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('profile-edit-email')), '');
    await tester.pump();
    await tester.tap(find.byKey(const Key('profile-edit-done')));
    await settle(tester);
    final put = b.requests.lastWhere((r) => r.method == 'PUT');
    expect(jsonDecode(put.body)['email'], isNull);
    expect(find.text('Добавить'), findsOneWidget);
  });

  testWidgets('editing: an empty name is explained and blocks Done; gender is chosen from a list', (tester) async {
    final b = backend();
    await pumpScreen(tester, screen, backend: b);
    await tester.tap(find.byKey(const Key('profile-edit')));
    await tester.pumpAndSettle();
    Finder done() => find.byKey(const Key('profile-edit-done'));

    await tester.enterText(find.widgetWithText(TextField, 'Aziz'), ' ');
    await tester.pump();
    expect(find.text('Имя: Обязательное поле'), findsOneWidget);
    expect(tester.widget<TextButton>(done()).onPressed, isNull);

    await tester.enterText(find.widgetWithText(TextField, ' '), 'Aziz');
    await tester.tap(find.text('Мужской'));
    await tester.pump();
    await tester.tap(done());
    await settle(tester);

    final put = b.requests.lastWhere((r) => r.method == 'PUT' && r.url.path == '/api/me/profile');
    expect(jsonDecode(put.body)['gender'], 'Male');
    expect(find.text('Мужской'), findsOneWidget); // the gender row of the profile
    expect(find.text('3 из 5 заполнено'), findsOneWidget);
  });

  testWidgets('the notifications row shows the unread count and opens the inbox', (tester) async {
    final b = backend()
      ..routes['/api/notifications'] = (_) => paged([
        {
          'id': 'n1',
          'type': 'TrainingSessionScheduled',
          'relatedEntityId': null,
          'payload': null,
          'isRead': false,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        },
      ]);
    await pumpScreen(tester, screen, backend: b);

    final row = find.byKey(const Key('open-notifications'));
    await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.descendant(of: row, matching: find.text('2')), findsOneWidget);

    final dashboardCalls = b.calls['/api/me/dashboard']!;
    await tester.tap(row);
    await settle(tester);
    expect(find.text('Назначена новая тренировка'), findsOneWidget);
    expect(find.byKey(const Key('mark-all-read')), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await settle(tester);
    expect(b.calls['/api/me/dashboard'], dashboardCalls + 1); // the count is refreshed on the way back
  });

  testWidgets('the language row switches the app language', (tester) async {
    await pumpScreen(tester, screen, backend: backend());
    await tapVisible(tester, find.text('Русский'));
    expect(find.text('O‘zbekcha'), findsOneWidget);

    await tester.tap(find.text('O‘zbekcha'));
    await tester.pumpAndSettle();
    final locale = tester.element(find.byType(ProfileScreen)).read<LocaleController>().locale;
    expect(locale.languageCode, 'uz');
  });

  testWidgets('the settings button offers the language switch and the password change', (tester) async {
    await pumpScreen(tester, screen, backend: backend());
    await tester.tap(find.byTooltip('Настройки'));
    await tester.pumpAndSettle();
    expect(find.text('RU'), findsOneWidget);
    expect(find.text('UZ'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-change-password')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('change-password-submit')), findsOneWidget);
  });

  testWidgets('change password: mismatching passwords are explained before any request', (tester) async {
    final b = backend();
    await pumpScreen(tester, screen, backend: b);
    await tapVisible(tester, find.byKey(const Key('open-change-password')));

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Secret123');
    await tester.enterText(fields.at(1), 'MyOwn12345');
    await tester.enterText(fields.at(2), 'MyOwn12346');
    await tester.tap(find.byKey(const Key('change-password-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Пароли не совпадают'), findsOneWidget);
    expect(b.requests.where((r) => r.url.path == '/api/auth/change-password'), isEmpty);
  });

  testWidgets('logout asks for confirmation', (tester) async {
    await pumpScreen(tester, screen, backend: backend());
    await tester.scrollUntilVisible(find.text('Fitness Formula · версия 1.0.0'), 300);
    await tester.tap(find.byKey(const Key('profile-logout')));
    await tester.pumpAndSettle();
    expect(find.text('Выйти из аккаунта?'), findsOneWidget);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(find.text('Выйти из аккаунта?'), findsNothing);
  });

  group('debug build: features without a backend say «скоро»', () {
    setUp(() => AppConfig.showUpcomingOverride = true);
    tearDown(() => AppConfig.showUpcomingOverride = null);

    testWidgets('photo, Face ID, support and club rules', (tester) async {
      await pumpScreen(tester, screen, backend: backend());

      await tester.tap(find.byTooltip('Сменить фото'));
      await tester.pump();
      expect(find.text('Смена фото скоро будет доступна'), findsOneWidget);

      for (final (row, message) in [
        ('Вход по Face ID', 'Вход по Face ID скоро будет доступен'),
        ('Поддержка', 'Связь с поддержкой клуба скоро появится в приложении'),
        ('Правила клуба', 'Правила клуба скоро появятся в приложении'),
      ]) {
        await tapVisible(tester, find.text(row));
        expect(find.text(message), findsOneWidget, reason: row);
      }
    });
  });
}
