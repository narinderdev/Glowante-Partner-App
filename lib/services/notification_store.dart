import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/api_service.dart';

const String _notificationsStorageKey = 'local_notifications';
const String _clearedUpToStorageKey = 'notifications_cleared_up_to';

class LocalNotificationItem {
  const LocalNotificationItem({
    required this.id,
    required this.title,
    required this.body,
    required this.receivedAt,
    required this.data,
  });

  final String id;
  final String title;
  final String body;
  final DateTime receivedAt;
  final Map<String, dynamic> data;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'body': body,
      'receivedAt': receivedAt.toIso8601String(),
      'data': data,
    };
  }

  /// Reads an item of `GET /user/notifications`.
  static LocalNotificationItem? fromServer(dynamic value) {
    if (value is! Map) return null;
    final data = Map<String, dynamic>.from(value);
    final createdAt = DateTime.tryParse(data['createdAt']?.toString() ?? '');
    if (createdAt == null) return null;

    return LocalNotificationItem(
      // The server sends no record id, so build a stable one.
      id: [
        data['notificationType'],
        data['appointmentId'],
        data['createdAt'],
      ].join('-'),
      title: data['notificationTitle']?.toString() ?? 'Glowante',
      body: data['notificationDescription']?.toString() ?? '',
      receivedAt: createdAt.toLocal(),
      data: data,
    );
  }

  static LocalNotificationItem? fromJson(dynamic value) {
    if (value is! Map) return null;

    final rawReceivedAt = value['receivedAt']?.toString();
    final receivedAt = rawReceivedAt == null
        ? null
        : DateTime.tryParse(rawReceivedAt)?.toLocal();
    if (receivedAt == null) return null;

    final rawData = value['data'];
    final data = <String, dynamic>{};
    if (rawData is Map) {
      rawData.forEach((key, value) => data[key.toString()] = value);
    }

    return LocalNotificationItem(
      id: value['id']?.toString() ??
          receivedAt.microsecondsSinceEpoch.toString(),
      title: value['title']?.toString() ?? 'Glowante',
      body: value['body']?.toString() ?? '',
      receivedAt: receivedAt,
      data: data,
    );
  }
}

/// One page of the user's notifications from the server, newest first.
class NotificationPage {
  const NotificationPage({required this.items, required this.hasMore});

  final List<LocalNotificationItem> items;
  final bool hasMore;
}

class NotificationStore {
  const NotificationStore._();

  /// Loads a page of the server's history, or null if it can't be reached.
  static Future<NotificationPage?> fetchPage(int page) async {
    final response = await ApiService().getUserNotifications(page: page);
    final data = response['data'];
    if (response['success'] != true || data is! Map || data['items'] is! List) {
      return null;
    }

    final prefs = await SharedPreferences.getInstance();
    final clearedUpTo =
        DateTime.tryParse(prefs.getString(_clearedUpToKey(prefs)) ?? '');
    final all = (data['items'] as List)
        .map(LocalNotificationItem.fromServer)
        .whereType<LocalNotificationItem>()
        .toList();
    final visible = clearedUpTo == null
        ? all
        : all.where((item) => item.receivedAt.isAfter(clearedUpTo)).toList();
    final totalPages = int.tryParse(data['totalPages']?.toString() ?? '') ?? 1;

    return NotificationPage(
      items: visible,
      // Newest first, so nothing after a cleared item is still visible.
      hasMore: page < totalPages && visible.length == all.length,
    );
  }

  static String _clearedUpToKey(SharedPreferences prefs) =>
      '${_clearedUpToStorageKey}_${prefs.get('user_id') ?? ''}';

  static Future<List<LocalNotificationItem>> load() async {
    final prefs = await SharedPreferences.getInstance();
    // Background pushes are saved by a separate isolate, so this isolate's
    // cached copy can be out of date.
    await prefs.reload();
    final rawItems = prefs.getStringList(_notificationsStorageKey) ?? const [];
    return rawItems
        .map((raw) {
          try {
            return LocalNotificationItem.fromJson(jsonDecode(raw));
          } catch (_) {
            return null;
          }
        })
        .whereType<LocalNotificationItem>()
        .toList()
      ..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
  }

  static Future<void> saveRemoteMessage(RemoteMessage message) async {
    final notification = message.notification;
    final title = notification?.title ??
        message.data['title']?.toString() ??
        message.data['notificationTitle']?.toString() ??
        'Glowante';
    final body = notification?.body ??
        message.data['body']?.toString() ??
        message.data['notification']?.toString() ??
        '';

    await save(
      LocalNotificationItem(
        id: message.messageId ??
            message.sentTime?.millisecondsSinceEpoch.toString() ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        title: title,
        body: body,
        receivedAt: DateTime.now(),
        data: Map<String, dynamic>.from(message.data),
      ),
    );
  }

  static Future<void> save(LocalNotificationItem item) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = await load();
    final deduped = [
      item,
      ...existing.where((existingItem) => existingItem.id != item.id),
    ].take(100).toList();

    await prefs.setStringList(
      _notificationsStorageKey,
      deduped.map((item) => jsonEncode(item.toJson())).toList(),
    );
  }

  /// Clears the list on this phone. The server keeps its history, so [newest]
  /// is remembered and only later notifications are shown from now on.
  static Future<void> clear({DateTime? newest}) async {
    final prefs = await SharedPreferences.getInstance();
    if (newest != null) {
      await prefs.setString(
        _clearedUpToKey(prefs),
        newest.toUtc().toIso8601String(),
      );
    }
    await prefs.remove(_notificationsStorageKey);
  }
}
