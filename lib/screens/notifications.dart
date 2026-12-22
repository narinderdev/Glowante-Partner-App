import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:bloc_onboarding/utils/refresh_feedback.dart';

import '../features/profile/widgets/profile_subpage_app_bar.dart';
import '../services/notification_store.dart';
import '../utils/colors.dart';
import 'package:bloc_onboarding/utils/localization_helper.dart';
import '../widgets/app_loader.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<LocalNotificationItem> _items = const [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = false;
  // The server could not be reached; showing pushes saved on this phone.
  bool _isOffline = false;
  int _page = 1;
  // Bumped on every reload or clear so older responses are ignored.
  int _loadSerial = 0;

  @override
  void initState() {
    super.initState();
    _loadNotifications();
  }

  Future<void> _loadNotifications() async {
    final serial = ++_loadSerial;
    if (mounted) {
      setState(() {
        _isLoading = true;
        _isLoadingMore = false;
      });
    }
    final page = await NotificationStore.fetchPage(1);
    final items = page?.items ?? await NotificationStore.load();
    if (!mounted || serial != _loadSerial) return;
    setState(() {
      _items = items;
      _page = 1;
      _hasMore = page?.hasMore ?? false;
      _isOffline = page == null;
      _isLoading = false;
    });
  }

  Future<void> _loadMore() async {
    if (_isLoading || _isLoadingMore || !_hasMore) return;
    final serial = _loadSerial;
    setState(() => _isLoadingMore = true);
    final page = await NotificationStore.fetchPage(_page + 1);
    if (!mounted || serial != _loadSerial) return;
    setState(() {
      _isLoadingMore = false;
      if (page == null) return; // Scrolling again retries.
      // A notification that arrived meanwhile shifts the pages by one.
      final knownIds = _items.map((item) => item.id).toSet();
      _items = [
        ..._items,
        ...page.items.where((item) => !knownIds.contains(item.id)),
      ];
      _page += 1;
      _hasMore = page.hasMore;
    });
  }

  Future<void> _clearNotifications() async {
    _loadSerial++;
    await NotificationStore.clear(
      newest: _items
          .map((item) => item.receivedAt)
          .reduce((a, b) => a.isAfter(b) ? a : b),
    );
    if (!mounted) return;
    setState(() {
      _items = const [];
      _hasMore = false;
      _isLoading = false;
      _isLoadingMore = false;
    });
  }

  Widget _buildOfflineNotice() {
    return Container(
      width: double.infinity,
      color: const Color(0xFFF6EFE3),
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              translateText('Could not load the latest notifications.'),
              style: const TextStyle(color: Color(0xFF6F665E), fontSize: 13),
            ),
          ),
          TextButton(
            onPressed: _loadNotifications,
            child: Text(
              translateText('Retry'),
              style: const TextStyle(color: AppColors.starColor),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFBFAF8),
      appBar: buildProfileSubpageAppBar(
        title: translateText('Notifications'),
        actions: [
          if (_items.isNotEmpty)
            TextButton(
              onPressed: _clearNotifications,
              child: Text(
                translateText('Clear'),
                style: const TextStyle(
                  color: AppColors.starColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_isOffline && !_isLoading) _buildOfflineNotice(),
          Expanded(child: _buildList()),
        ],
      ),
    );
  }

  Widget _buildList() {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.extentAfter < 400) _loadMore();
        return false;
      },
      child: Stack(
        children: [
          RefreshIndicator(
            color: AppColors.starColor,
            onRefresh: () => RefreshFeedback.playAndDetach(_loadNotifications),
            child: _items.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 140),
                      Icon(
                        Icons.notifications_none_rounded,
                        color: Colors.grey.shade400,
                        size: 56,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        translateText('No notifications yet'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFF2B241E),
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  )
                : ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    itemCount: _items.length + (_isLoadingMore ? 1 : 0),
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      if (index == _items.length) {
                        return Center(
                          child: AppLoader.inline(
                            size: 22,
                            strokeWidth: 2,
                            color: AppColors.starColor,
                          ),
                        );
                      }
                      return _NotificationCard(item: _items[index]);
                    },
                  ),
          ),
          if (_isLoading)
            Positioned.fill(
              child: AbsorbPointer(
                child: Container(
                  color: const Color(0x99FBFAF8),
                  child: AppLoader.page(),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({required this.item});

  final LocalNotificationItem item;

  @override
  Widget build(BuildContext context) {
    final timeLabel = DateFormat('dd MMM, hh:mm a').format(item.receivedAt);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE8DED7)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F000000),
            blurRadius: 14,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              color: Color(0xFFF6EFE3),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.notifications_none_rounded,
              color: AppColors.starColor,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title.isEmpty ? translateText('Glowante') : item.title,
                  style: const TextStyle(
                    color: Color(0xFF1F1B18),
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (item.body.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    item.body,
                    style: const TextStyle(
                      color: Color(0xFF6F665E),
                      fontSize: 13,
                      height: 1.35,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  timeLabel,
                  style: const TextStyle(
                    color: Color(0xFF9A8E84),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
