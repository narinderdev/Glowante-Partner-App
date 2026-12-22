import 'dart:convert';

import 'package:bloc_onboarding/services/notification_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

LocalNotificationItem _item(String id) => LocalNotificationItem(
      id: id,
      title: 'Booking',
      body: 'New booking',
      receivedAt: DateTime(2026, 12, 16),
      data: const {},
    );

void main() {
  test('notifications saved while the app was in the background are kept',
      () async {
    SharedPreferences.setMockInitialValues({});
    expect(await NotificationStore.load(), isEmpty);

    // Written by the background isolate, behind this isolate's cache.
    await SharedPreferencesStorePlatform.instance.setValue(
      'StringList',
      'flutter.local_notifications',
      [jsonEncode(_item('background').toJson())],
    );
    expect((await NotificationStore.load()).single.id, 'background');

    await NotificationStore.save(_item('foreground'));
    expect((await NotificationStore.load()).map((item) => item.id),
        unorderedEquals(['background', 'foreground']));
  });
}
