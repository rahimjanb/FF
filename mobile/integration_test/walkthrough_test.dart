// Walks every screen of the client and trainer apps against a REAL running backend and keeps a screenshot of each,
// so a person can look for overflow stripes, cut-off or untranslated text and broken states (docs/TESTING.md).
// Uses the short development logins (debug builds of the app, Development backend): client 3/3, trainer 2/2.
//   SCREENSHOTS_DIR=/tmp/shots flutter drive --driver=test_driver/screenshots.dart \
//     --target=integration_test/walkthrough_test.dart -d <simulator> --dart-define=API_URL=http://127.0.0.1:5080
// Optional: --dart-define=WALK_DELETE_PHONE=+998... --dart-define=WALK_DELETE_PASSWORD=... signs in as a throwaway
// client at the end and deletes that account from the profile (never pass a real client).
// A failing step is recorded with a screenshot and the walk goes on; the test fails at the end listing every step.
import 'dart:io';

import 'package:fitness_formulasi/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const clientLogin = String.fromEnvironment('WALK_CLIENT', defaultValue: '3');
const trainerLogin = String.fromEnvironment('WALK_TRAINER', defaultValue: '2');
// A client with a real phone number signs in with its own password (the short dev logins use the login itself).
const clientPassword = String.fromEnvironment('WALK_CLIENT_PASSWORD', defaultValue: clientLogin);
const deletePhone = String.fromEnvironment('WALK_DELETE_PHONE');
const deletePassword = String.fromEnvironment('WALK_DELETE_PASSWORD');
const only = String.fromEnvironment('WALK_ONLY'); // e.g. "client", "trainer", "uz", "delete"

Future<void> settle(WidgetTester tester, [int seconds = 2]) async {
  for (var i = 0; i < seconds * 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// On a simulator the app can write straight into a folder of the Mac: much faster than sending every screenshot
/// back through the driver at the end. Leave empty on a real device (SCREENSHOTS_DIR on the driver side then).
const directShotsDir = String.fromEnvironment('WALK_SHOTS_DIR');

Future<bool> waitFor(WidgetTester tester, Finder finder, {int seconds = 30}) async {
  for (var i = 0; i < seconds * 10 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return finder.evaluate().isNotEmpty;
}

/// Vertical lists only: horizontal ones (banner carousel, chips) must not be scrolled by mistake.
Finder vertical() => find.byWidgetPredicate((w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final failures = <String>[];
  var shotNo = 0;

  Future<void> shot(String name) async {
    shotNo++;
    final fileName = '${shotNo.toString().padLeft(2, '0')}-$name';
    final bytes = await binding.takeScreenshot(fileName);
    if (directShotsDir.isNotEmpty) {
      await File('$directShotsDir/$fileName.png').writeAsBytes(bytes);
      (binding.reportData?['screenshots'] as List?)?.removeLast();
    }
  }

  bool wanted(String part) => only.isEmpty || only.split(',').contains(part);

  testWidgets('walk every screen', (tester) async {
    // Layout problems (RenderFlex overflow etc.) are reported through FlutterError; keep them as failures too.
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      failures.add('FlutterError: ${details.exceptionAsString().split('\n').first}');
      previous?.call(details);
    };
    addTearDown(() => FlutterError.onError = previous);

    Future<void> step(String name, Future<void> Function() body) async {
      try {
        await body();
      } catch (e) {
        failures.add('$name: $e');
        try {
          await shot('FAILED-$name');
        } catch (_) {}
        // Back to a known place: close sheets and pushed screens.
        for (var i = 0; i < 3; i++) {
          await tester.binding.handlePopRoute();
          await settle(tester, 1);
        }
      }
    }

    Future<void> tapText(String text) async {
      await tester.tap(find.text(text).last);
      await settle(tester, 3);
    }

    Future<void> scrollTo(Finder finder) async {
      await tester.scrollUntilVisible(finder, 300, scrollable: vertical().last);
      await settle(tester, 1);
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await settle(tester, 2);
    }

    Future<void> signOut() async {
      final appBar = find.byKey(const Key('appbar-logout')).hitTestable();
      if (appBar.evaluate().isNotEmpty) {
        await tester.tap(appBar);
      } else {
        await tapText(find.text('Профиль').evaluate().isNotEmpty ? 'Профиль' : 'Profil');
        final button = find.byKey(const Key('profile-logout'));
        await scrollTo(button);
        await tester.tap(button);
      }
      await settle(tester);
      await tester.tap(find.byKey(const Key('logout-confirm')));
      await waitFor(tester, find.byKey(const Key('login-phone')));
      await settle(tester);
    }

    Future<void> signIn(String phone, String password) async {
      await tester.enterText(find.byKey(const Key('login-phone')), phone);
      await tester.enterText(find.byKey(const Key('login-password')), password);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester, 1);
      if (find.byKey(const Key('login-submit')).hitTestable().evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('login-submit')));
      }
      await settle(tester, 4);
    }

    if (Platform.isAndroid) await binding.convertFlutterSurfaceToImage();
    app.main();
    await settle(tester, 5);
    if (!await waitFor(tester, find.byKey(const Key('login-phone')), seconds: 8)) {
      await signOut();
    }
    await shot('login');

    // ---------------- Client ----------------
    if (wanted('client') || wanted('uz')) {
      await signIn(clientLogin, clientPassword);
      expect(await waitFor(tester, find.byKey(const Key('home-qr-pass'))), isTrue, reason: 'client home');
      await settle(tester, 4);
    }

    if (wanted('client')) {
      await step('home', () async {
        await shot('home');
        await tester.drag(vertical().last, const Offset(0, -500));
        await settle(tester, 2);
        await shot('home-scrolled');
        await tester.drag(vertical().last, const Offset(0, -900));
        await settle(tester, 2);
        await shot('home-bottom');
        await tester.drag(vertical().last, const Offset(0, 3000));
        await settle(tester, 2);
        // Pull to refresh.
        await tester.fling(vertical().last, const Offset(0, 400), 1500);
        await settle(tester, 3);
      });

      await step('banner', () async {
        final banners = find.byKey(const Key('home-banners'));
        if (banners.evaluate().isEmpty) return;
        await scrollTo(banners);
        await tester.tap(banners);
        await settle(tester, 3);
        await shot('banner-detail');
        await back();
      });

      await step('notifications', () async {
        await tester.tap(find.byTooltip('Уведомления').first);
        await settle(tester, 4);
        await shot('notifications');
        await back();
      });

      await step('membership', () async {
        await tapText('Абонемент');
        await settle(tester, 2);
        await shot('membership');
        await tester.drag(vertical().last, const Offset(0, -700));
        await settle(tester, 2);
        await shot('membership-scrolled');
        await tester.drag(vertical().last, const Offset(0, -1400));
        await settle(tester, 2);
        await shot('membership-bottom');
        await tester.drag(vertical().last, const Offset(0, 4000));
        await settle(tester, 1);
      });

      await step('qr-pass', () async {
        final qr = find.byKey(const Key('show-qr-pass'));
        await scrollTo(qr);
        await tester.tap(qr);
        await settle(tester, 4);
        await shot('qr-pass');
        await back();
      });

      await step('face-access', () async {
        final face = find.byKey(const Key('face-access-tile'));
        await scrollTo(face);
        await tester.tap(face);
        await settle(tester, 4);
        await shot('face-access');
        await tester.drag(vertical().last, const Offset(0, -700));
        await settle(tester, 1);
        await shot('face-access-scrolled');
        await back();
      });

      await step('trainers', () async {
        await tapText('Тренеры');
        await settle(tester, 2);
        await shot('trainers');
        final filters = find.byKey(const Key('trainer-filters-button'));
        if (filters.evaluate().isNotEmpty) {
          await tester.tap(filters);
          await settle(tester, 2);
          await shot('trainer-filters');
          await back();
        }
        final search = find.byKey(const Key('trainer-search'));
        if (search.evaluate().isNotEmpty) {
          await tester.enterText(search, 'zzzz');
          await settle(tester, 3);
          await shot('trainers-nothing-found');
          await tester.enterText(search, '');
          await settle(tester, 3);
        }
        // The dev trainer's card opens the trainer's page.
        final trainer = find.textContaining('Dev Trainer');
        if (trainer.evaluate().isNotEmpty) {
          await tester.tap(trainer.first);
          await settle(tester, 3);
          await shot('trainer-detail');
          await back();
        }
      });

      await step('workouts', () async {
        await tapText('Тренировки');
        await settle(tester, 2);
        await shot('workouts');
        await tester.drag(vertical().last, const Offset(0, -700));
        await settle(tester, 2);
        await shot('workouts-scrolled');
      });

      await step('nutrition-hub', () async {
        await tapText('Сводка');
        final card = find.byKey(const Key('home-nutrition'));
        await tester.scrollUntilVisible(card, 300, scrollable: vertical().last);
        await settle(tester, 1);
        await tester.tap(card);
        await waitFor(tester, find.byKey(const Key('hub-diary')));
        await settle(tester, 3);
        await shot('nutrition-hub');
        await tester.drag(vertical().last, const Offset(0, -700));
        await settle(tester, 2);
        await shot('nutrition-hub-scrolled');
        await tester.drag(vertical().last, const Offset(0, 2000));
        await settle(tester, 1);
      });

      await step('nutrition-camera-without-ai', () async {
        final camera = find.byKey(const Key('hub-camera'));
        if (camera.evaluate().isEmpty) return;
        await scrollTo(camera);
        await tester.tap(camera);
        await settle(tester, 3);
        await shot('nutrition-camera-without-ai');
        await back();
      });

      await step('nutrition-diary', () async {
        final diary = find.byKey(const Key('hub-diary'));
        await scrollTo(diary);
        await tester.tap(diary);
        await waitFor(tester, find.byKey(const Key('diary-totals')));
        await settle(tester, 3);
        await shot('diary');
        await tester.tap(find.byKey(const Key('diary-prev')));
        await settle(tester, 3);
        await shot('diary-yesterday');
        await tester.tap(find.byKey(const Key('diary-next')));
        await settle(tester, 2);
      });

      await step('nutrition-search', () async {
        final search = find.byKey(const Key('food-search'));
        if (search.evaluate().isEmpty) {
          await shot('diary-no-search-button');
          return;
        }
        await tester.tap(search.first);
        await settle(tester, 3);
        await shot('food-search');
        final field = find.byKey(const Key('food-search-field'));
        await tester.enterText(field, 'гречка');
        await settle(tester, 4);
        await shot('food-search-results');
        await tester.enterText(field, 'qqqzzzxx');
        await settle(tester, 4);
        await shot('food-search-nothing');
        await back();
        await back(); // diary → hub
      });

      await step('nutrition-analytics', () async {
        final analytics = find.byKey(const Key('hub-analytics'));
        if (analytics.evaluate().isEmpty) return;
        await scrollTo(analytics);
        await tester.tap(analytics);
        await settle(tester, 4);
        await shot('nutrition-analytics');
        await back();
      });

      await step('nutrition-profile', () async {
        final settings = find.byKey(const Key('hub-settings'));
        if (settings.evaluate().isEmpty) return;
        await tester.tap(settings.first);
        await settle(tester, 4);
        await shot('nutrition-profile');
        await back();
      });

      await step('nutrition-back', () async {
        await back(); // hub → home
        await settle(tester, 2);
        expect(find.byKey(const Key('home-qr-pass')), findsWidgets);
      });

      await step('profile', () async {
        await tapText('Профиль');
        await settle(tester, 3);
        await shot('profile');
        await tester.drag(vertical().last, const Offset(0, -700));
        await settle(tester, 2);
        await shot('profile-scrolled');
        await tester.drag(vertical().last, const Offset(0, -1400));
        await settle(tester, 2);
        await shot('profile-bottom');
        await tester.drag(vertical().last, const Offset(0, 4000));
        await settle(tester, 1);
      });

      await step('profile-edit', () async {
        await tester.tap(find.byKey(const Key('profile-edit')));
        await settle(tester, 3);
        await shot('profile-edit');
        await back();
      });

      await step('profile-email', () async {
        final email = find.byKey(const Key('profile-email'));
        await scrollTo(email);
        await tester.tap(email);
        await settle(tester, 3);
        final field = find.byKey(const Key('profile-edit-email'));
        await tester.enterText(field, 'not-an-email');
        await tester.tap(find.byKey(const Key('profile-edit-done')));
        await settle(tester, 3);
        await shot('profile-email-invalid');
        await tester.enterText(field, 'dev.client@example.com');
        await tester.tap(find.byKey(const Key('profile-edit-done')));
        await settle(tester, 4);
        await shot('profile-email-saved');
      });

      await step('change-password', () async {
        final open = find.byKey(const Key('open-change-password'));
        await scrollTo(open);
        await tester.tap(open);
        await settle(tester, 3);
        await shot('change-password');
        // Wrong current password: the server answers with a friendly error.
        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), 'wrong-password');
        await tester.enterText(fields.at(1), 'NewPassw0rd1');
        await tester.enterText(fields.at(2), 'NewPassw0rd1');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settle(tester, 1);
        await tester.tap(find.byKey(const Key('change-password-submit')));
        await settle(tester, 4);
        await shot('change-password-wrong-current');
        await back();
      });
    }

    if (wanted('uz')) {
      await step('switch-to-uz', () async {
        await tapText('Профиль');
        await settle(tester, 2);
        final language = find.text('Русский');
        await scrollTo(language);
        await tester.tap(language.last);
        await settle(tester, 2);
        await shot('language-sheet');
        await tester.tap(find.text('O‘zbekcha').last);
        await settle(tester, 3);
        await tester.drag(vertical().last, const Offset(0, 4000));
        await settle(tester, 1);
        await shot('uz-profile');
        await tester.drag(vertical().last, const Offset(0, -1400));
        await settle(tester, 2);
        await shot('uz-profile-bottom');
      });
      await step('uz-tabs', () async {
        await tapText('Asosiy');
        await settle(tester, 2);
        await shot('uz-home');
        await tester.drag(vertical().last, const Offset(0, -900));
        await settle(tester, 2);
        await shot('uz-home-scrolled');
        await tapText('Abonement');
        await shot('uz-membership');
        await tester.drag(vertical().last, const Offset(0, -900));
        await settle(tester, 2);
        await shot('uz-membership-scrolled');
        await tapText('Murabbiylar');
        await shot('uz-trainers');
        await tapText('Mashg‘ulotlar');
        await shot('uz-workouts');
      });
      await step('uz-nutrition', () async {
        await tapText('Asosiy');
        final card = find.byKey(const Key('home-nutrition'));
        await tester.scrollUntilVisible(card, 300, scrollable: vertical().last);
        await tester.tap(card);
        await waitFor(tester, find.byKey(const Key('hub-diary')));
        await settle(tester, 3);
        await shot('uz-nutrition-hub');
        final diary = find.byKey(const Key('hub-diary'));
        await scrollTo(diary);
        await tester.tap(diary);
        await settle(tester, 4);
        await shot('uz-diary');
        await back();
        await back();
      });
      await step('uz-face-and-notifications', () async {
        await tester.tap(find.byTooltip('Bildirishnomalar').first);
        await settle(tester, 3);
        await shot('uz-notifications');
        await back();
        await tapText('Abonement');
        final face = find.byKey(const Key('face-access-tile'));
        await scrollTo(face);
        await tester.tap(face);
        await settle(tester, 3);
        await shot('uz-face-access');
        await back();
        final qr = find.byKey(const Key('show-qr-pass'));
        await scrollTo(qr);
        await tester.tap(qr);
        await settle(tester, 3);
        await shot('uz-qr-pass');
        await back();
      });
      await step('switch-to-ru', () async {
        await tapText('Profil');
        final language = find.text('O‘zbekcha');
        await scrollTo(language);
        await tester.tap(language.last);
        await settle(tester, 2);
        await tester.tap(find.text('Русский').last);
        await settle(tester, 3);
        expect(find.text('Профиль'), findsWidgets);
      });
    }

    if (wanted('client') || wanted('uz')) {
      await step('client-sign-out', signOut);
    }

    // ---------------- Trainer ----------------
    if (wanted('trainer')) {
      await step('trainer', () async {
        await signIn(trainerLogin, trainerLogin);
        await settle(tester, 3);
        await shot('trainer-requests');
        await tapText('Клиенты');
        await shot('trainer-clients');
        await tapText('Расписание');
        await shot('trainer-schedule');
        final create = find.text('Новая тренировка');
        if (create.evaluate().isNotEmpty) {
          await tester.tap(create.last);
          await settle(tester, 3);
          await shot('trainer-new-session');
          await back();
        }
        await tapText('Профиль');
        await shot('trainer-profile');
        await tester.drag(vertical().last, const Offset(0, -900));
        await settle(tester, 2);
        await shot('trainer-profile-scrolled');
      });
      await step('trainer-sign-out', signOut);
    }

    // ---------------- Account deletion (a throwaway client) ----------------
    if (wanted('delete') && deletePhone.isNotEmpty) {
      await step('delete-account', () async {
        await signIn(deletePhone, deletePassword);
        if (find.byKey(const Key('home-qr-pass')).evaluate().isEmpty) {
          // A password set by staff must be changed first.
          await shot('delete-forced-password');
        }
        await waitFor(tester, find.byKey(const Key('home-qr-pass')));
        await shot('delete-home-empty');
        await tapText('Абонемент');
        await shot('delete-membership-empty');
        await tapText('Тренировки');
        await shot('delete-workouts-empty');
        await tapText('Профиль');
        final button = find.byKey(const Key('profile-delete-account'));
        await scrollTo(button);
        await tester.tap(button);
        await settle(tester, 2);
        await shot('delete-sheet');
        await tester.enterText(find.byKey(const Key('delete-account-password')), deletePassword);
        await settle(tester, 1);
        await tester.tap(find.byKey(const Key('delete-account-confirm')));
        await waitFor(tester, find.byKey(const Key('login-phone')));
        await settle(tester, 1);
        await shot('delete-done');
        // The account is gone: signing in again fails with a clear message.
        await signIn(deletePhone, deletePassword);
        await shot('delete-sign-in-again');
        expect(find.byKey(const Key('login-phone')), findsOneWidget);
      });
    }

    expect(failures, isEmpty, reason: failures.join('\n'));
  });
}
