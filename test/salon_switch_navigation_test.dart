import 'dart:convert';

import 'package:bloc_onboarding/bloc/category/category_cubit.dart';
import 'package:bloc_onboarding/bloc/salon/salon_list_cubit.dart';
import 'package:bloc_onboarding/repositories/salon_repository.dart';
import 'package:bloc_onboarding/screens/bottom_nav.dart';
import 'package:bloc_onboarding/services/language_listener.dart';
import 'package:bloc_onboarding/services/stylist_branch_selection.dart';
import 'package:bloc_onboarding/services/user_role_session.dart';
import 'package:bloc_onboarding/widgets/shared_bottom_nav_bar.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<Map<String, dynamic>> _salons = [];

// Every screen gets the same salon list; any other endpoint returns no data.
final _client = MockClient((request) async {
  final isSalonList = request.url.path.contains('salon') &&
      !request.url.path.contains('client');
  return http.Response(
    jsonEncode({
      'success': true,
      'data': isSalonList ? _salons : <String, dynamic>{},
    }),
    200,
    headers: {'content-type': 'application/json'},
  );
});

Future<void> _pumpNav(WidgetTester tester) async {
  tester.view.physicalSize = const Size(824, 1830);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final repository = SalonRepository();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        RepositoryProvider<SalonRepository>.value(value: repository),
        BlocProvider(create: (_) => SalonListCubit(repository)),
        BlocProvider(create: (_) => CategoryCubit(repository)),
        ChangeNotifierProvider(create: (_) => LanguageListener()),
      ],
      child: const MaterialApp(home: BottomNav()),
    ),
  );
  await _settle(tester);
}

// The loaders animate forever, so pumpAndSettle would never return.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void _navTest(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(
      name, (tester) => http.runWithClient(() => body(tester), () => _client));
}

void main() {
  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({'user_token': 'test'});
    StylistBranchSelectionStore.selectionNotifier.value =
        const StylistBranchSelection();
  });
  Finder inNavBar(String label) => find.descendant(
        of: find.byType(SharedBottomNavBar),
        matching: find.text(label),
      );

  _navTest('salon switching reloads tab access from the selected branch',
      (tester) async {
    _salons = [
      {
        'id': 1,
        'name': 'New Look Salon',
        'branches': [
          {
            'id': 2,
            'name': 'Main',
            'role': {
              'id': 8,
              'code': 'salon_owner',
              'permissions': ['bookings.view'],
            },
          },
        ],
      },
      {
        'id': 102,
        'name': 'Glam & Glow',
        'branches': [
          {
            'id': 104,
            'name': 'Glam & Glow',
            'role': {
              'id': 386,
              'code': 'salon_owner',
              'permissions': [
                'bookings.view',
                'clients.view',
                'catalog.view',
                'team.view',
              ],
            },
          },
        ],
      },
    ];
    final user = <String, dynamic>{
      'roles': [
        {'id': 8, 'code': 'salon_owner', 'branchId': 2},
        {'id': 386, 'code': 'salon_owner', 'branchId': 104},
      ],
      'salons': _salons,
      'userBranches': [],
    };
    final session = UserRoleSession.instance;
    await session.persistUserRoles(user);
    await session.persistUserSalons(user);
    await session.persistUserPermissions(user);
    // Simulate an existing session whose permissions cache omitted Glam & Glow.
    // Its nested branch role still carries the authoritative permission list.
    final cachedPrefs = await SharedPreferences.getInstance();
    await cachedPrefs.setString(
        UserRoleSession.branchPermissionsJsonKey,
        jsonEncode({
          '2': ['bookings.view']
        }));
    await StylistBranchSelectionStore.save(
      salonId: 1,
      branchId: 2,
      salonName: 'New Look Salon',
      branchName: 'Main',
    );
    await _pumpNav(tester);
    SharedBottomNavBar bar() => tester.widget(find.byType(SharedBottomNavBar));
    expect(bar().destinations[1].enabled, isTrue);
    expect(bar().destinations[3].enabled, isFalse);

    await StylistBranchSelectionStore.save(
      salonId: 102,
      branchId: 104,
      salonName: 'Glam & Glow',
      branchName: 'Glam & Glow',
    );
    await _settle(tester);
    expect(bar().destinations[1].enabled, isTrue);
    expect(bar().destinations[3].enabled, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('primary_role_id'), 386);
    await tester.tap(inNavBar('Catalog'));
    await _settle(tester);
    expect(bar().currentIndex, 3);

    await StylistBranchSelectionStore.save(
      salonId: 1,
      branchId: 2,
      salonName: 'New Look Salon',
      branchName: 'Main',
    );
    await _settle(tester);
    expect(bar().destinations[3].enabled, isFalse);
    expect(bar().currentIndex, 0);

    // Switch again before the first permission reload can finish.
    await StylistBranchSelectionStore.save(
      salonId: 102,
      branchId: 104,
      salonName: 'Glam & Glow',
      branchName: 'Glam & Glow',
    );
    await StylistBranchSelectionStore.save(
      salonId: 1,
      branchId: 2,
      salonName: 'New Look Salon',
      branchName: 'Main',
    );
    await _settle(tester);
    expect(prefs.getInt('primary_role_id'), 8);
    expect(bar().destinations[3].enabled, isFalse);
  });
}
