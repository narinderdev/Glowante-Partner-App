import 'dart:convert';

import 'package:bloc_onboarding/bloc/category/category_cubit.dart';
import 'package:bloc_onboarding/bloc/salon/salon_list_cubit.dart';
import 'package:bloc_onboarding/repositories/salon_repository.dart';
import 'package:bloc_onboarding/screens/bottom_nav.dart';
import 'package:bloc_onboarding/screens/owner_branch_clients_screen.dart';
import 'package:bloc_onboarding/screens/salons_screen.dart';
import 'package:bloc_onboarding/services/language_listener.dart';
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

Future<void> _pumpNav(WidgetTester tester, {bool openSalons = false}) async {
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
      child: MaterialApp(home: BottomNav(openSalons: openSalons)),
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
    _salons = [
      {
        'id': 1,
        'name': 'Test Salon',
        'branches': [
          {'id': 10, 'name': 'Main Branch'},
        ],
      },
    ];
  });

  Finder inNavBar(String label) => find.descendant(
        of: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'SharedBottomNavBar'),
        matching: find.text(label),
      );

  _navTest('Clients is the third tab and Salons is in the side menu',
      (tester) async {
    await _pumpNav(tester);

    expect(inNavBar('Clients'), findsOneWidget);
    expect(inNavBar('Salons'), findsNothing);
    expect(find.byType(OwnerBranchClientsScreen), findsNothing);

    await tester.tap(inNavBar('Clients'));
    await _settle(tester);
    expect(find.byType(OwnerBranchClientsScreen), findsOneWidget);

    await tester.tap(inNavBar('Home'));
    await _settle(tester);
    await tester.tap(find.byIcon(Icons.menu_rounded));
    await _settle(tester);
    final drawer = find.byType(Drawer);
    expect(find.descendant(of: drawer, matching: find.text('Clients')),
        findsNothing);

    await tester
        .tap(find.descendant(of: drawer, matching: find.text('Salons')));
    await _settle(tester);
    expect(find.byType(SalonsScreen), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await _settle(tester);
    expect(find.byType(SalonsScreen), findsNothing);
  });

  _navTest('an owner without a salon can reach Salons but not Clients',
      (tester) async {
    _salons = [];
    await _pumpNav(tester);

    await tester.tap(inNavBar('Clients'));
    await _settle(tester);
    expect(find.byType(OwnerBranchClientsScreen), findsNothing);

    await tester.tap(find.byIcon(Icons.menu_rounded));
    await _settle(tester);
    await tester.tap(find.descendant(
        of: find.byType(Drawer), matching: find.text('Salons')));
    await _settle(tester);
    expect(find.byType(SalonsScreen), findsOneWidget);
  });

  _navTest('openSalons lands on Salons with Home underneath', (tester) async {
    await _pumpNav(tester, openSalons: true);
    expect(find.byType(SalonsScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await _settle(tester);
    expect(find.byType(SalonsScreen), findsNothing);
    expect(inNavBar('Home'), findsOneWidget);
  });
}
