import 'package:fitness_formulasi/ui/client/notifications_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'fake_backend.dart';
import 'screen_harness.dart';

Map<String, dynamic> _notification(String id, {bool read = false}) => {
  'id': id,
  'type': 'TrainingSessionScheduled',
  'relatedEntityId': null,
  'payload': null,
  'isRead': read,
  'createdAt': DateTime.now().toUtc().toIso8601String(),
};

void main() {
  testWidgets('«Прочитать все» without a connection says so and keeps the list', (tester) async {
    final b = FakeBackend();
    b.routes['/api/notifications'] = (_) => paged([_notification('n1')]);
    b.routes['/api/notifications/read-all'] = (_) => throw http.ClientException('Connection refused');
    await pumpScreen(tester, const NotificationsScreen(), backend: b);

    await tester.tap(find.byKey(const Key('mark-all-read')));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Нет соединения с сервером'), findsOneWidget);
    expect(find.text('Назначена новая тренировка'), findsOneWidget);
  });

  testWidgets('an empty list can still be pulled to refresh', (tester) async {
    final b = FakeBackend();
    var items = <Map<String, dynamic>>[];
    b.routes['/api/notifications'] = (_) => paged(items);
    await pumpScreen(tester, const NotificationsScreen(), backend: b);
    expect(find.text('Уведомлений нет'), findsOneWidget);

    items = [_notification('n1')];
    await tester.fling(find.byType(ListView), const Offset(0, 400), 1500);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('Назначена новая тренировка'), findsOneWidget);
  });
}
