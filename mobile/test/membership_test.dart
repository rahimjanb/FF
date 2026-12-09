import 'dart:convert';

import 'package:fitness_formulasi/data/models.dart';
import 'package:fitness_formulasi/ui/client/membership_screen.dart';
import 'package:fitness_formulasi/ui/client/qr_pass_sheet.dart';
import 'package:fitness_formulasi/ui/formatters.dart';
import 'package:fitness_formulasi/ui/widgets/af.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'fake_backend.dart';
import 'screen_harness.dart';

/// Money as rendered: thousands separated by a no-break space.
String sum(String digits) => '${digits.replaceAll(' ', ' ')} сум';

void main() {
  const screen = Scaffold(body: MembershipScreen());

  FakeBackend backendWith({required List<Map<String, dynamic>> memberships, List<Map<String, dynamic>>? plans}) {
    final b = FakeBackend();
    b.routes['/api/me/memberships'] = (_) => memberships;
    if (plans != null) b.routes['/api/me/plans'] = (_) => plans;
    return b;
  }

  /// Membership requests kept by the fake backend: POST adds a pending one, cancel withdraws it.
  List<Map<String, dynamic>> withRequests(FakeBackend b, List<Map<String, dynamic>> plans) {
    final requests = <Map<String, dynamic>>[];
    b.routes['/api/me/membership-requests'] = (req) {
      if (req.method != 'POST') return requests;
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final r = {
        'id': 'r${requests.length + 1}',
        'kind': body['kind'],
        'status': 'Pending',
        'responseComment': null,
        'createdAt': '2026-10-28T10:00:00Z',
        'plan': plans.firstWhere((p) => p['id'] == body['planId']),
      };
      requests.add(r);
      return r;
    };
    b.routes['/api/me/membership-requests/r1/cancel'] = (_) {
      requests.first['status'] = 'Cancelled';
      return requests.first;
    };
    return requests;
  }

  group('without a membership: plans', () {
    final plans = [
      FakeBackend.plan('p1', 'Безлимит', days: 30, price: 350000),
      FakeBackend.plan('p2', 'Пакет 8', days: 30, price: 250000, visitLimit: 8),
      FakeBackend.plan('p3', 'Безлимит 3', days: 90, price: 900000),
    ];

    testWidgets('lists real plans by duration, recalculates the total and sends a request paid at the desk', (
      tester,
    ) async {
      final b = backendWith(memberships: [], plans: plans);
      final requests = withRequests(b, plans);
      await pumpScreen(tester, screen, backend: b);

      expect(find.text('ВЫБЕРИТЕ ТАРИФ'), findsOneWidget);
      expect(find.text('1 мес'), findsOneWidget);
      expect(find.text('3 мес'), findsOneWidget);
      expect(find.text('Безлимит'), findsWidgets);
      expect(find.text('Пакет 8'), findsOneWidget);
      expect(find.text('Итого за 1 месяц'), findsOneWidget);

      await tester.tap(find.text('Пакет 8'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Оформить «Пакет 8»'), 200);
      expect(find.text(sum('250 000')), findsNWidgets(2)); // card and total

      await tester.scrollUntilVisible(find.text('3 мес'), -200);
      await tester.tap(find.text('3 мес'));
      await tester.pumpAndSettle();
      expect(find.text('Пакет 8'), findsNothing);
      await tester.scrollUntilVisible(find.text('Оформить «Безлимит 3»'), 200);
      expect(find.text('Итого за 3 месяца'), findsOneWidget);
      // The card shows the price per month, the total the price of the plan.
      expect(find.text(sum('300 000')), findsOneWidget);
      expect(find.text(sum('900 000')), findsOneWidget);

      expect(find.text('Оплата на ресепшене'), findsOneWidget);
      await tester.tap(find.text('Оформить «Безлимит 3»'));
      await settle(tester);
      expect(requests.single['kind'], 'New');
      expect(requests.single['plan']['id'], 'p3');
      expect(find.text('Заявка отправлена. Оплатите абонемент на ресепшене клуба.'), findsOneWidget);

      // The pending request replaces the checkout and can be withdrawn.
      await tester.scrollUntilVisible(find.byKey(const Key('pending-membership-request')), -200);
      expect(find.text('Новый абонемент «Безлимит 3»'), findsOneWidget);
      expect(find.text('Ожидает оплаты на ресепшене'), findsOneWidget);
      expect(find.byKey(const Key('checkout-plan')), findsNothing);
      await tester.tap(find.byKey(const Key('cancel-membership-request')));
      await settle(tester);
      expect(find.byKey(const Key('pending-membership-request')), findsNothing);
    });

    testWidgets('pull-to-refresh shows the plans on sale now, not the durations of the first load', (tester) async {
      // Regression: the duration tabs were computed once per screen, so a plan published (or withdrawn) while the
      // screen was open did not appear after refreshing, and a withdrawn duration left an empty tab selected.
      final b = backendWith(memberships: [], plans: plans);
      await pumpScreen(tester, screen, backend: b);
      await tester.tap(find.text('3 мес'));
      await tester.pumpAndSettle();
      expect(find.text('Безлимит 3'), findsOneWidget);

      b.routes['/api/me/plans'] = (_) => [
        plans[0],
        plans[1],
        FakeBackend.plan('p6', 'Полгода', days: 180, price: 1700000),
      ];
      await tester.fling(find.byType(ListView).first, const Offset(0, 500), 1000);
      await settle(tester);
      expect(find.text('6 мес'), findsOneWidget);
      expect(find.text('3 мес'), findsNothing);
      expect(find.text('Безлимит'), findsWidgets, reason: 'the withdrawn duration falls back to the first one');
      await tester.tap(find.text('6 мес'));
      await tester.pumpAndSettle();
      expect(find.text('Полгода'), findsOneWidget);
    });

    testWidgets('a longer plan cheaper per month than the monthly one shows the discount and the saving', (
      tester,
    ) async {
      await pumpScreen(tester, screen, backend: backendWith(memberships: [], plans: plans));
      // The badge of the longest term: 900 000 for three months instead of 3 × 350 000.
      expect(find.text('−14%'), findsOneWidget);
      expect(find.textContaining('Экономия'), findsNothing, reason: 'the monthly plan has nothing to save');

      await tester.tap(find.text('3 мес'));
      await tester.pumpAndSettle();
      expect(find.text('−14%'), findsNWidgets(2)); // the term and the plan
      expect(find.text(sum('350 000')), findsOneWidget, reason: 'the monthly price struck through');
      await tester.scrollUntilVisible(find.byKey(const Key('checkout-plan')), 200);
      expect(find.text('Экономия ${sum('150 000')}'), findsOneWidget);
    });

    testWidgets('no plans on sale explains where to ask', (tester) async {
      await pumpScreen(
        tester,
        screen,
        backend: backendWith(memberships: [], plans: []),
      );
      expect(find.text('Тарифы пока не опубликованы'), findsOneWidget);
    });
  });

  group('with a membership: management', () {
    testWidgets('shows the pass, terms and empty history; guest visits and auto-renewal are stage 2', (
      tester,
    ) async {
      await pumpScreen(tester, screen, backend: backendWith(memberships: [FakeBackend.membership()]));

      expect(find.text('Gold 30'), findsOneWidget);
      expect(find.text('АКТИВЕН'), findsOneWidget);
      expect(find.bySemanticsLabel('Осталось 12 дней'), findsOneWidget); // the ring of days left
      expect(find.text('12'), findsOneWidget);
      expect(find.text('из 30 дн.'), findsOneWidget);
      expect(find.text('03.11.2026'), findsOneWidget);
      expect(find.text('Aziz'), findsOneWidget);
      expect(find.text('Показать QR-пропуск'), findsOneWidget);
      expect(find.bySemanticsLabel('Гость, скоро'), findsOneWidget);
      expect(find.bySemanticsLabel('Заморозить, скоро'), findsNothing);
      expect(find.text('Номер'), findsNothing, reason: 'the API has no membership number');

      await tester.scrollUntilVisible(find.text('Здесь появятся прошлые абонементы'), 200);
      expect(find.text('05.10.2026'), findsOneWidget); // start date in the terms
      expect(find.text('Недоступна'), findsOneWidget); // a 30-day plan cannot be frozen
      expect(find.text('Автопродление'), findsOneWidget);

      // Debug builds show what is coming instead of doing nothing.
      await tester.tap(find.bySemanticsLabel('Гость, скоро'));
      await tester.pump();
      expect(find.text('Гостевые визиты скоро будут доступны'), findsOneWidget);
    });

    testWidgets('a week or less left is shown as expiring; past memberships form the history', (tester) async {
      final old = FakeBackend.membership(status: 'Expired', daysLeft: 0)
        ..['id'] = 'm0'
        ..['planName'] = 'Старый тариф';
      await pumpScreen(tester, screen, backend: backendWith(memberships: [FakeBackend.membership(daysLeft: 5), old]));
      expect(find.text('СКОРО ИСТЕКАЕТ'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Старый тариф'), 200);
      expect(find.text('Истёк'), findsOneWidget);
    });

    testWidgets('QR pass: a code to scan, and the desk accepting it is confirmed on the phone', (tester) async {
      final b = backendWith(memberships: [FakeBackend.membership()]);
      String? lastVisit;
      b.routes['/api/me/pass'] = (_) => FakeBackend.pass(lastVisitAt: lastVisit);
      await pumpScreen(tester, screen, backend: b);

      await tester.tap(find.byKey(const Key('show-qr-pass')));
      await settle(tester);
      expect(find.byKey(const Key('qr-pass')), findsOneWidget);
      expect(find.textContaining('Код обновится через'), findsOneWidget);
      expect(find.text('Код меняется каждые 30 секунд — скриншот не подойдёт'), findsOneWidget);

      lastVisit = '2026-10-28T10:00:10Z';
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(QrPassSheet.pollEvery);
      await settle(tester);
      expect(find.text('Вход отмечен'), findsOneWidget);
      await tester.tap(find.text('Закрыть'));
      await settle(tester);
    });

    testWidgets('renew preselects the current plan and sends a renewal paid at the desk', (tester) async {
      final plans = [FakeBackend.plan('p1', 'Gold 30'), FakeBackend.plan('p2', 'Silver 30', price: 250000)];
      final b = backendWith(memberships: [FakeBackend.membership()], plans: plans);
      final requests = withRequests(b, plans);
      await pumpScreen(tester, screen, backend: b);

      await tester.tap(find.byKey(const Key('action-renew')));
      await settle(tester);
      expect(find.text('Продление абонемента'), findsOneWidget);
      expect(find.text('Текущий'), findsOneWidget);
      await tester.tap(find.byKey(const Key('send-membership-request')));
      await settle(tester);
      expect(requests.single['kind'], 'Renew');
      expect(requests.single['plan']['id'], 'p1');
      expect(find.byKey(const Key('plan-request-sheet')), findsNothing);
      expect(find.text('Продление «Gold 30»'), findsOneWidget);

      // One request at a time.
      await tester.tap(find.byKey(const Key('action-renew')));
      await tester.pumpAndSettle();
      expect(find.text('У вас уже есть заявка на абонемент'), findsOneWidget);
      expect(find.byKey(const Key('plan-request-sheet')), findsNothing);
    });

    testWidgets('change offers the other plans and sends a plan change paid at the desk', (tester) async {
      final plans = [FakeBackend.plan('p1', 'Gold 30'), FakeBackend.plan('p2', 'Silver 30', price: 250000)];
      final b = backendWith(memberships: [FakeBackend.membership()], plans: plans);
      final requests = withRequests(b, plans);
      await pumpScreen(tester, screen, backend: b);

      await tester.tap(find.byKey(const Key('action-change')));
      await settle(tester);
      expect(find.text('Смена тарифа'), findsOneWidget);
      expect(find.byKey(const Key('request-plan-p1')), findsNothing, reason: 'not the current plan');
      expect(find.byKey(const Key('request-plan-p2')), findsOneWidget);
      await tester.tap(find.byKey(const Key('send-membership-request')));
      await settle(tester);
      expect(requests.single['kind'], 'Change');
      expect(requests.single['plan']['id'], 'p2');
      expect(find.text('Смена плана «Silver 30»'), findsOneWidget);
    });

    testWidgets('change without other plans on sale says so and sends nothing', (tester) async {
      final plans = [FakeBackend.plan('p1', 'Gold 30')];
      final b = backendWith(memberships: [FakeBackend.membership()], plans: plans);
      final requests = withRequests(b, plans);
      await pumpScreen(tester, screen, backend: b);

      await tester.tap(find.byKey(const Key('action-change')));
      await settle(tester);
      expect(find.text('Других планов сейчас нет'), findsOneWidget);
      expect(tester.widget<PrimaryButton>(find.byKey(const Key('send-membership-request'))).onPressed, isNull);
      expect(requests, isEmpty);
    });

    testWidgets('a frozen membership shows the freeze, the moved end date and warns on the QR pass', (tester) async {
      final frozen = FakeBackend.membership(status: 'Frozen')
        ..['freezeStartDate'] = '2026-10-27'
        ..['freezeEndDate'] = '2026-11-05';
      await pumpScreen(tester, screen, backend: backendWith(memberships: [frozen]));
      expect(find.text('Заморожен с 27.10.2026 по 05.11.2026'), findsOneWidget);
      expect(find.text('Срок продлён до 03.11.2026'), findsOneWidget);

      // A current freeze can be ended from the sheet.
      await tester.tap(find.byKey(const Key('action-freeze')));
      await settle(tester);
      expect(find.byKey(const Key('freeze-sheet')), findsOneWidget);
      expect(find.byKey(const Key('unfreeze')), findsOneWidget);
      expect(find.text('Неиспользованные дни заморозки вычтутся из срока абонемента.'), findsOneWidget);
      await tester.tapAt(const Offset(200, 60));
      await settle(tester);

      await tester.tap(find.byKey(const Key('show-qr-pass')));
      await settle(tester);
      expect(find.text('Абонемент сейчас не действует — на ресепшене вас не пропустят'), findsOneWidget);
      await tester.tap(find.text('Закрыть'));
      await settle(tester);
    });

    Map<String, dynamic> longMembership({int allowed = 3, int used = 0}) => FakeBackend.membership()
      ..['planName'] = 'Годовой'
      ..['startDate'] = '2026-10-05'
      ..['endDate'] = '2027-10-04'
      ..['freezesAllowed'] = allowed
      ..['freezesUsed'] = used;

    testWidgets('the client freezes a long membership: freezes left, 14 days from today by default', (tester) async {
      final b = backendWith(memberships: [longMembership(used: 1)]);
      Map<String, dynamic>? sent;
      b.routes['/api/me/memberships/m1/freeze'] = (req) {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return longMembership(used: 2);
      };
      await pumpScreen(tester, screen, backend: b);
      expect(find.bySemanticsLabel('Заморозить, 2/3'), findsOneWidget);

      await tester.tap(find.byKey(const Key('action-freeze')));
      await settle(tester);
      expect(find.text('Осталось заморозок: 2 из 3'), findsOneWidget);
      expect(find.textContaining('до 30 дней за раз'), findsOneWidget);
      expect(find.text('14 дней'), findsWidgets);
      expect(find.text('Абонемент продлится до 18 октября 2027'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('freeze-submit')));
      await tester.tap(find.byKey(const Key('freeze-submit')));
      await settle(tester);
      final today = Fmt('ru').clubToday();
      String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      expect(sent, {'startDate': day(today), 'endDate': day(DateTime(today.year, today.month, today.day + 13))});
      expect(find.byKey(const Key('freeze-sheet')), findsNothing);
      expect(find.text('Абонемент заморожен'), findsOneWidget);
    });

    testWidgets('memberships shorter than six months cannot be frozen', (tester) async {
      await pumpScreen(tester, screen, backend: backendWith(memberships: [FakeBackend.membership()]));
      expect(find.bySemanticsLabel('Заморозить'), findsOneWidget, reason: 'no freezes counter without freezes');
      await tester.tap(find.byKey(const Key('action-freeze')));
      await settle(tester);
      expect(find.byKey(const Key('freeze-unavailable')), findsOneWidget);
      expect(find.text('Заморозка доступна только для абонементов от 6 месяцев'), findsOneWidget);
      expect(find.byKey(const Key('freeze-submit')), findsNothing);
    });

    testWidgets('once all freezes are used the sheet says so', (tester) async {
      await pumpScreen(tester, screen, backend: backendWith(memberships: [longMembership(used: 3)]));
      expect(find.bySemanticsLabel('Заморозить, 0/3'), findsOneWidget);
      await tester.tap(find.byKey(const Key('action-freeze')));
      await settle(tester);
      expect(find.text('Вы использовали все заморозки этого абонемента'), findsOneWidget);
      expect(find.byKey(const Key('freeze-submit')), findsNothing);
    });

    testWidgets('a frozen 12-month membership is still a 12-month plan; its end date moved', (tester) async {
      // Regression: the term was counted from the start to the moved end date, so 365 days frozen for 30 showed
      // "13 месяцев".
      final frozen = longMembership(used: 1)
        ..['endDate'] = '2027-11-03'
        ..['durationDays'] = 365;
      await pumpScreen(tester, screen, backend: backendWith(memberships: [frozen]));
      expect(find.textContaining('12 месяцев'), findsWidgets);
      expect(find.textContaining('13 месяцев'), findsNothing);
      expect(find.text('из 395 дн.'), findsOneWidget, reason: 'days left still count the calendar up to the moved end');
    });

    testWidgets('a renewal the club rejected shows the reason under the pass', (tester) async {
      final b = backendWith(memberships: [FakeBackend.membership()]);
      b.routes['/api/me/membership-requests'] = (_) => [
        {
          'id': 'r1',
          'kind': 'Renew',
          'status': 'Rejected',
          'responseComment': 'Оплата не поступила',
          'createdAt': DateTime.now().toUtc().subtract(const Duration(hours: 3)).toIso8601String(),
          'respondedAt': DateTime.now().toUtc().subtract(const Duration(hours: 1)).toIso8601String(),
          'plan': FakeBackend.plan('p1', 'Gold 30'),
        },
      ];
      await pumpScreen(tester, screen, backend: b);
      expect(find.byKey(const Key('rejected-membership-request')), findsOneWidget);
      expect(find.text('Заявка на «Gold 30» отклонена'), findsOneWidget);
      expect(find.text('Причина: Оплата не поступила'), findsOneWidget);
    });

    testWidgets('a stale action answered by the API is explained, not a generic error', (tester) async {
      final b = backendWith(memberships: [longMembership()]);
      // Staff cancelled the membership while the client had the screen open.
      b.routes['/api/me/memberships/m1/freeze'] = (_) => http.Response(
        jsonEncode({
          'title': 'Only an active membership can be frozen.',
          'status': 409,
          'code': 'membership_not_active',
        }),
        409,
        headers: {'content-type': 'application/problem+json'},
      );
      await pumpScreen(tester, screen, backend: b);
      await tester.tap(find.byKey(const Key('action-freeze')));
      await settle(tester);
      await tester.ensureVisible(find.byKey(const Key('freeze-submit')));
      await tester.tap(find.byKey(const Key('freeze-submit')));
      await settle(tester);
      expect(find.text('Абонемент сейчас не действует, заморозить его нельзя'), findsOneWidget);
    });

    testWidgets('an upcoming membership is managed, not offered again', (tester) async {
      await pumpScreen(
        tester,
        screen,
        backend: backendWith(memberships: [FakeBackend.membership(status: 'Upcoming')]),
      );
      expect(find.text('СКОРО НАЧНЁТСЯ'), findsOneWidget);
      expect(find.text('ВЫБЕРИТЕ ТАРИФ'), findsNothing);
      expect(find.byKey(const Key('checkout-plan')), findsNothing);
    });
  });

  group('discounts follow from the club prices only', () {
    MembershipPlan plan(String id, {int days = 30, num price = 350000, int? visits}) =>
        MembershipPlan.fromJson(FakeBackend.plan(id, id, days: days, price: price, visitLimit: visits));

    test('against the shortest plan of the same type, per month', () {
      final month = plan('m', price: 400000), year = plan('y', days: 365, price: 3600000);
      expect(planListPrice(year, [month, year]), 4800000);
      expect(planDiscountPercent(year, [month, year]), 25);
      expect(planListPrice(month, [month, year]), isNull);
    });

    test('visit packs only against packs with as many visits a month', () {
      final p8 = plan('8', visits: 8, price: 300000);
      final p24 = plan('24', days: 90, visits: 24, price: 810000);
      final p12 = plan('12', days: 90, visits: 12, price: 500000);
      final unlimited = plan('u', price: 100000);
      expect(planDiscountPercent(p24, [p8, p24, p12, unlimited]), 10);
      expect(planListPrice(p12, [p8, p24, p12, unlimited]), isNull);
    });

    test('nothing when the base plan is ambiguous or the longer plan is not cheaper', () {
      final day = plan('day', price: 250000), full = plan('full', price: 450000);
      final quarter = plan('q', days: 90, price: 1200000);
      expect(planListPrice(quarter, [day, full, quarter]), isNull, reason: 'two monthly plans of the same type');
      expect(planListPrice(quarter, [full, quarter]), 1350000);
      expect(planListPrice(plan('q2', days: 90, price: 1500000), [full]), isNull);
    });
  });

  testWidgets('load error offers a retry', (tester) async {
    final b = FakeBackend();
    var fail = true;
    b.routes['/api/me/plans'] = (_) => fail
        ? http.Response('{"title":"x","status":500,"code":"server_error"}', 500)
        : [FakeBackend.plan('p1', 'Gold 30')];
    await pumpScreen(tester, screen, backend: b);
    expect(find.text('Повторить'), findsOneWidget);

    fail = false;
    await tester.tap(find.text('Повторить'));
    await settle(tester);
    expect(find.text('Gold 30'), findsOneWidget);
  });
}
