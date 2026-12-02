import 'package:fitness_formulasi/data/models.dart';
import 'package:fitness_formulasi/ui/client/home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_backend.dart';
import 'screen_harness.dart';

/// Club time is UTC+5.
DateTime toClub(DateTime instant) => instant.toUtc().add(const Duration(hours: 5));

/// The instant of a club-local wall time.
DateTime club(int y, int m, int d, [int h = 0, int min = 0]) =>
    DateTime.utc(y, m, d, h, min).subtract(const Duration(hours: 5));

TrainingSession sessionAt(DateTime startsAt, TrainingSessionStatus status, {int minutes = 60}) => TrainingSession(
  id: '$startsAt$status',
  startsAt: startsAt,
  durationMinutes: minutes,
  status: status,
  trainer: PersonRef('t1', 'Dilshod', 'Rashidov'),
  client: PersonRef('c1', 'Aziz', 'Karimov'),
);

void main() {
  group('SummaryWeek', () {
    // Wednesday 2 December 2026, 12:00 in the club.
    final today = DateTime(2026, 12, 2);
    final now = club(2026, 12, 2, 12);

    test('counts visits per club day of the current week, Monday first', () {
      final week = SummaryWeek.from(
        today: today,
        toClub: toClub,
        now: now,
        ended: const [],
        visits: [
          club(2026, 11, 29, 23, 30), // Sunday of the previous week
          club(2026, 11, 30, 0, 30), // Monday just after midnight in the club (still Sunday in UTC)
          club(2026, 11, 30, 18),
          club(2026, 12, 1, 9),
          club(2026, 12, 2, 8),
        ],
      );
      expect(week.monday, DateTime.utc(2026, 11, 30));
      expect(week.visitsByDay, [2, 1, 1, 0, 0, 0, 0]);
      expect(week.visits, 4);
      expect(week.daysVisited, 3);
    });

    test('sessions held this week: completed or over, never cancelled, not upcoming, not last week', () {
      final week = SummaryWeek.from(
        today: today,
        toClub: toClub,
        now: now,
        visits: const [],
        ended: [
          sessionAt(club(2026, 11, 30, 10), TrainingSessionStatus.completed),
          sessionAt(club(2026, 12, 1, 10), TrainingSessionStatus.scheduled), // over, not marked by the trainer
          sessionAt(club(2026, 12, 1, 18), TrainingSessionStatus.cancelled),
          sessionAt(club(2026, 12, 2, 11, 30), TrainingSessionStatus.completed), // marked while it still runs
          sessionAt(club(2026, 12, 2, 11, 30), TrainingSessionStatus.scheduled), // not over yet
          sessionAt(club(2026, 11, 29, 10), TrainingSessionStatus.completed), // last week
        ],
      );
      expect(week.sessions, 3);
    });

    test('sessions stay unknown when they could not be loaded', () {
      final week = SummaryWeek.from(today: today, toClub: toClub, now: now, visits: const [], ended: null);
      expect(week.sessions, isNull);
      expect(week.visits, 0);
      expect(week.daysVisited, 0);
    });

    test('goals are constants: the API has none, and it does not record when a client leaves', () {
      expect(SummaryWeek.visitsGoal, 8);
      expect(SummaryWeek.sessionsGoal, 5);
      expect(SummaryWeek.daysGoal, 5);
    });
  });

  group('Summary screen', () {
    final now = DateTime.now();
    final c = toClub(now);
    // Club-local wall time today, as an instant.
    DateTime todayAt(int h) => club(c.year, c.month, c.day, h);

    Future<List<int>> pumpHome(WidgetTester tester, FakeBackend b) async {
      final tabs = <int>[];
      await pumpScreen(
        tester,
        Scaffold(body: HomeScreen(onNavigate: tabs.add)),
        backend: b,
      );
      return tabs;
    }

    FakeBackend backend({bool membership = true, String? lastVisitAt}) {
      final b = FakeBackend();
      b.routes['/api/me/dashboard'] = (_) => {
        ...FakeBackend.dashboard(),
        'currentMembership': membership ? FakeBackend.membership() : null,
        'visits': {'thisMonth': 4, 'total': 17, 'lastVisitAt': lastVisitAt},
      };
      b.routes['/api/me/profile'] = (_) => profileJson(withTrainer: false);
      return b;
    }

    testWidgets('rings show this week\'s visits, sessions and days in the club against the goals', (tester) async {
      final b = backend(lastVisitAt: todayAt(8).toIso8601String());
      b.routes['/api/me/visits'] = (_) => paged([
        for (final h in [7, 8, 9]) {'id': 'v$h', 'visitedAt': todayAt(h).toIso8601String()},
      ]);
      b.routes['/api/me/training-sessions'] = (req) => paged(
        req.url.queryParameters['scope'] == 'History'
            ? [
                session('s1', todayAt(0), status: 'Completed', minutes: 15),
                session('s2', todayAt(0), status: 'Completed', minutes: 15),
                session('s3', todayAt(0), status: 'Cancelled', minutes: 15),
              ]
            : [],
      );
      await pumpHome(tester, b);

      expect(find.text('Активность'), findsOneWidget);
      expect(find.textContaining('3/8 РАЗ', findRichText: true), findsOneWidget);
      expect(find.textContaining('2/5 ЗАН.', findRichText: true), findsOneWidget);
      expect(find.textContaining('1/5 ДН.', findRichText: true), findsOneWidget);
      // The avatar shows the initials from the profile.
      expect(find.text('AK'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('Тренды'), 300, scrollable: find.byType(Scrollable).first);
      await tester.scrollUntilVisible(
        find.byKey(const Key('home-visits-last')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('3 РАЗ', findRichText: true), findsOneWidget); // visits this week
      expect(find.text('17'), findsOneWidget); // all visits
      expect(find.text('Сегодня'), findsOneWidget); // last visit
      expect(find.textContaining('4 посещения'), findsOneWidget); // this month, next to the month name
    });

    testWidgets('without a membership: the empty card leads to the plans, the QR pass stays', (tester) async {
      final tabs = await pumpHome(tester, backend(membership: false));

      expect(find.text('Нет действующего абонемента'), findsOneWidget);
      expect(find.text('Выберите тариф онлайн или оформите на ресепшене клуба'), findsOneWidget);
      expect(find.byKey(const Key('home-membership-ring')), findsNothing);
      // Sessions could not be loaded (the fake answers 404): no made-up zero.
      expect(find.textContaining('—/5 ЗАН.', findRichText: true), findsOneWidget);

      await tester.tap(find.text('Выбрать тариф'));
      await settle(tester);
      expect(tabs, [1]);

      await tester.tap(find.byKey(const Key('home-qr-pass')));
      await settle(tester);
      expect(find.byKey(const Key('qr-pass')), findsOneWidget);
    });

    testWidgets('an active membership shows its plan, term and a ring of the days left', (tester) async {
      final tabs = await pumpHome(tester, backend());

      expect(find.text('Gold 30'), findsOneWidget);
      expect(find.text('Активен'), findsOneWidget);
      expect(find.text('Действует до 3 ноября 2026'), findsOneWidget);
      final ring = find.byKey(const Key('home-membership-ring'));
      expect(ring, findsOneWidget);
      expect(find.descendant(of: ring, matching: find.text('12')), findsOneWidget);

      await tester.tap(find.text('Мой абонемент'));
      await settle(tester);
      expect(tabs, [1]);
    });

    testWidgets('the avatar opens the profile, the schedule link the workouts, the trainer card the trainers', (
      tester,
    ) async {
      final tabs = await pumpHome(tester, backend());

      await tester.tap(find.byKey(const Key('home-avatar')));
      await tester.tap(find.text('Расписание'));
      await tester.scrollUntilVisible(
        find.byKey(const Key('home-trainer')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('home-trainer')));
      await settle(tester);
      expect(tabs, [4, 3, 2]);
      expect(find.text('Тренер не выбран'), findsOneWidget);
    });

    testWidgets('the last visit is «—» when there was none', (tester) async {
      await pumpHome(tester, backend());
      await tester.scrollUntilVisible(
        find.byKey(const Key('home-visits-last')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.descendant(of: find.byKey(const Key('home-visits-last')), matching: find.text('—')), findsOneWidget);
    });
  });
}
