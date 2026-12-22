import 'dart:convert';

import 'package:bloc_onboarding/screens/notifications.dart';
import 'package:bloc_onboarding/services/notification_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _limit = 20;
late List<Map<String, dynamic>> _history;
late bool _serverDown;

Map<String, dynamic> _notification(int appointmentId) => {
      'notificationType': 'appointment_requested',
      'branchId': 30,
      'userId': 162,
      'notificationTitle': 'New appointment request',
      'notificationDescription': 'Booking $appointmentId',
      'createdAt': DateTime.utc(2026, 12, 11, 6)
          .add(Duration(minutes: appointmentId))
          .toIso8601String(),
      'appointmentId': appointmentId,
    };

final _client = MockClient((request) async {
  if (_serverDown) return http.Response('{"message":"down"}', 500);
  expect(request.url.path, '/user/notifications');
  final page = int.parse(request.url.queryParameters['page']!);
  return http.Response(
    jsonEncode({
      'success': true,
      'message': 'Success',
      'data': {
        'items': _history.skip((page - 1) * _limit).take(_limit).toList(),
        'total': _history.length,
        'page': page,
        'limit': _limit,
        'totalPages': (_history.length / _limit).ceil(),
      },
    }),
    200,
  );
});

// The loaders animate forever, so pumpAndSettle would never return.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _open(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(const MaterialApp(home: NotificationsScreen()));
  await _settle(tester);
}

void _screenTest(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(
      name, (tester) => http.runWithClient(() => body(tester), () => _client));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(
        {'user_token': 'test', 'user_id': 162});
    _serverDown = false;
    _history = [_notification(2), _notification(1)];
  });

  _screenTest('shows the history from the server', (tester) async {
    await _open(tester);
    expect(find.text('Booking 2'), findsOneWidget);
    expect(find.text('Booking 1'), findsOneWidget);
  });

  _screenTest('loads older pages while scrolling', (tester) async {
    _history = [for (var id = 45; id > 0; id--) _notification(id)];
    await _open(tester);
    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -900));
      await _settle(tester);
    }
    expect(find.text('Booking 1'), findsOneWidget);
  });

  _screenTest('clearing hides old notifications but not new ones',
      (tester) async {
    await _open(tester);
    await tester.tap(find.text('Clear'));
    await _settle(tester);
    expect(find.text('No notifications yet'), findsOneWidget);

    _history = [_notification(3), ..._history];
    await _open(tester);
    expect(find.text('Booking 3'), findsOneWidget);
    expect(find.text('Booking 2'), findsNothing);
  });

  _screenTest('falls back to saved pushes when the server fails',
      (tester) async {
    await NotificationStore.save(
      LocalNotificationItem(
        id: 'push',
        title: 'Saved push',
        body: '',
        receivedAt: DateTime(2026, 12, 11),
        data: const {},
      ),
    );
    _serverDown = true;
    await _open(tester);
    expect(find.text('Saved push'), findsOneWidget);

    _serverDown = false;
    await tester.tap(find.text('Retry'));
    await _settle(tester);
    expect(find.text('Booking 2'), findsOneWidget);
    expect(find.text('Saved push'), findsNothing);
  });
}
