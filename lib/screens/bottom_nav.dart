import 'dart:async';

import 'package:bloc_onboarding/bloc/salon/salon_list_cubit.dart';
import 'package:bloc_onboarding/utils/localization_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/provider.dart';

import '../services/language_listener.dart';
import '../services/push_notification_service.dart';
import '../services/stylist_branch_selection.dart';
import '../services/user_role_session.dart';
import '../widgets/shared_bottom_nav_bar.dart';
import 'Bookings.dart';
import 'category_screen.dart';
import 'owner_branch_clients_screen.dart';
import 'owner_dashboard_screen.dart';
import 'owner_more_screen.dart';
import 'profile_screen.dart';
import 'salons_screen.dart';

class BottomNav extends StatefulWidget {
  const BottomNav({
    super.key,
    this.tabIndex = 0,
    this.openSalons = false,
  });

  final int tabIndex;

  /// Opens the Salons screen on top of the selected tab. Salons is not a tab,
  /// it lives in the Home side menu, so flows that used to land on it (e.g.
  /// after adding a salon) pass this instead of a tab index.
  final bool openSalons;

  @override
  State<BottomNav> createState() => _BottomNavState();
}

class _BottomNavState extends State<BottomNav> {
  static const List<List<String>> _tabPermissionRequirements = [
    <String>[],
    <String>['bookings.view'],
    <String>['clients.view'],
    <String>['catalog.view'],
    <String>[],
  ];
  static const int _tabCount = 5;

  late int _currentIndex;
  late final GlobalKey<BookingsScreenState> _bookingsScreenKey;
  late final GlobalKey<OwnerBranchClientsScreenState> _clientsScreenKey;
  late final GlobalKey<CategoryScreenState> _categoryScreenKey;
  late final VoidCallback _branchSelectionListener;
  StreamSubscription<BookingNotificationPayload>? _navPushSub;
  int _permissionLoadSerial = 0;
  Set<String> _permissions = const <String>{};
  bool _hasPermissionPayload = false;
  // Clients loads its data as soon as it is built, so it is only built once
  // the tab is first opened (IndexedStack would otherwise build it at launch,
  // even for staff who are not allowed to see it).
  bool _clientsTabOpened = false;

  @override
  void initState() {
    super.initState();
    _bookingsScreenKey = GlobalKey<BookingsScreenState>();
    _clientsScreenKey = GlobalKey<OwnerBranchClientsScreenState>();
    _categoryScreenKey = GlobalKey<CategoryScreenState>();
    _currentIndex = widget.tabIndex.clamp(0, _tabCount - 1);
    _clientsTabOpened = _currentIndex == 2;
    debugPrint(
        '[HomeReach] Owner home shell initialized with tabIndex=$_currentIndex');
    _branchSelectionListener = () {
      if (mounted) unawaited(_loadPermissions());
    };
    StylistBranchSelectionStore.selectionNotifier
        .addListener(_branchSelectionListener);
    unawaited(_loadPermissions().then((_) {
      if (mounted && widget.openSalons && _canViewSalons) _openSalons();
    }));
    // The no-salon lock below depends on this list, and nothing in the tabs
    // is guaranteed to load it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(context.read<SalonListCubit>().loadSalons());
    });

    if (_currentIndex == 3) {
      // Landed directly on Catalog (e.g. straight after adding a salon),
      // not via a later tab tap — still counts as the tab being visible.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _categoryScreenKey.currentState
            ?.refreshFromCurrentSelection(tabBecameActive: true);
      });
    }

    final pendingNotification =
        PushNotificationService.instance.pendingNavigationEvent;
    if (pendingNotification != null && pendingNotification.wasTapped) {
      _handleTabSelect(1, animate: false);
    }

    _navPushSub =
        PushNotificationService.instance.bookingNotifications.listen((payload) {
      if (!payload.wasTapped || !mounted) {
        return;
      }
      if (_currentIndex == 1) {
        return;
      }
      _handleTabSelect(1);
    });
  }

  @override
  void didUpdateWidget(covariant BottomNav oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabIndex != widget.tabIndex) {
      _handleTabSelect(widget.tabIndex.clamp(0, _tabCount - 1));
    }
  }

  @override
  void dispose() {
    StylistBranchSelectionStore.selectionNotifier
        .removeListener(_branchSelectionListener);
    _navPushSub?.cancel();
    super.dispose();
  }

  Future<void> _loadPermissions() async {
    final serial = ++_permissionLoadSerial;
    final hasPermissionPayload =
        await UserRoleSession.instance.hasPersistedPermissions();
    final selection = await StylistBranchSelectionStore.load();
    final permissions = hasPermissionPayload
        ? await UserRoleSession.instance.loadPermissions(
            branchId: selection.branchId,
          )
        : <String>{};
    if (!mounted || serial != _permissionLoadSerial) return;
    setState(() {
      _hasPermissionPayload = hasPermissionPayload;
      _permissions = permissions;
    });
  }

  bool _isTabAllowed(int index) {
    if (index < 0 || index >= _tabPermissionRequirements.length) return false;
    final requiredPermissions = _tabPermissionRequirements[index];
    if (requiredPermissions.isEmpty || !_hasPermissionPayload) return true;
    return requiredPermissions.any(_permissions.contains);
  }

  bool get _canViewSalons =>
      !_hasPermissionPayload || _permissions.contains('salons.view');

  void _openSalons() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SalonsScreen()),
    );
  }

  Future<void> _handleTabSelect(int index, {bool animate = true}) async {
    if (_shouldRestrictToHome() && index != 0) return;
    if (!_isTabAllowed(index)) return;
    _setCurrentIndex(index, animate: animate);
  }

  // An owner without a salon can only use Home, and Salons from there.
  bool _shouldRestrictToHome() {
    final salonState = context.read<SalonListCubit>().state;
    return salonState.status == SalonListStatus.success &&
        salonState.salons.isEmpty;
  }

  void _setCurrentIndex(int index, {bool animate = true}) {
    if (_currentIndex == index && animate) {
      if (index == 1) {
        unawaited(
          _bookingsScreenKey.currentState?.refreshFromCurrentSelection(
                resetDateToToday: true,
              ) ??
              Future<void>.value(),
        );
      } else if (index == 2) {
        _clientsScreenKey.currentState?.refreshFromCurrentSelection();
      } else if (index == 3) {
        _categoryScreenKey.currentState
            ?.refreshFromCurrentSelection(tabBecameActive: true);
      }
      return;
    }

    if (_currentIndex == 3 && index != 3) {
      _categoryScreenKey.currentState?.hidePredefinedServicesHint();
    }

    if (mounted) {
      setState(() {
        _currentIndex = index;
        if (index == 2) _clientsTabOpened = true;
      });
    } else {
      _currentIndex = index;
    }
    if (index == 2) {
      // Null on the first visit, when the screen loads itself.
      _clientsScreenKey.currentState?.refreshFromCurrentSelection();
    }
    if (index == 3) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _categoryScreenKey.currentState
            ?.refreshFromCurrentSelection(tabBecameActive: true);
      });
    } else if (index == 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(
          _bookingsScreenKey.currentState?.refreshFromCurrentSelection(
                resetDateToToday: true,
              ) ??
              Future<void>.value(),
        );
      });
    }
    debugPrint('[HomeReach] Owner home shell active tab=$_currentIndex');
  }

  void _openProfileMenu() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ProfileScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    context.watch<LanguageListener>();
    final salonState = context.watch<SalonListCubit>().state;
    final restrictToHome = salonState.status == SalonListStatus.success &&
        salonState.salons.isEmpty;

    if (restrictToHome && _currentIndex != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_shouldRestrictToHome() || _currentIndex == 0) {
          return;
        }
        _setCurrentIndex(0, animate: false);
      });
    }
    if (!_isTabAllowed(_currentIndex)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _isTabAllowed(_currentIndex)) return;
        _setCurrentIndex(0, animate: false);
      });
    }

    final destinations = [
      SharedBottomNavDestination(
        icon: Icons.dashboard_outlined,
        activeIcon: Icons.dashboard_rounded,
        label: context.t('Home'),
        enabled: true,
      ),
      SharedBottomNavDestination(
        icon: Icons.calendar_month_outlined,
        activeIcon: Icons.calendar_month_outlined,
        label: context.t('Bookings'),
        enabled: !restrictToHome && _isTabAllowed(1),
      ),
      SharedBottomNavDestination(
        icon: Icons.groups_outlined,
        activeIcon: Icons.groups_outlined,
        label: context.t('Clients'),
        enabled: !restrictToHome && _isTabAllowed(2),
      ),
      SharedBottomNavDestination(
        icon: Icons.content_cut_rounded,
        activeIcon: Icons.content_cut_rounded,
        label: context.t('Catalog'),
        enabled: !restrictToHome && _isTabAllowed(3),
      ),
      SharedBottomNavDestination(
        icon: Icons.more_horiz_rounded,
        activeIcon: Icons.more_horiz_rounded,
        label: context.t('More'),
        enabled: !restrictToHome,
      ),
    ];

    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: [
          OwnerDashboardScreen(
            onOpenMoreTab: _openProfileMenu,
            onOpenSalons: _canViewSalons ? _openSalons : null,
          ),
          BookingsScreen(key: _bookingsScreenKey),
          if (_clientsTabOpened)
            OwnerBranchClientsScreen(key: _clientsScreenKey)
          else
            const SizedBox.shrink(),
          CategoryScreen(key: _categoryScreenKey),
          const OwnerMoreScreen(),
        ],
      ),
      bottomNavigationBar: SharedBottomNavBar(
        destinations: destinations,
        currentIndex: _currentIndex,
        onSelect: (index) => _handleTabSelect(index),
      ),
    );
  }
}
