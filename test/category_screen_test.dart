import 'dart:convert';

import 'package:bloc_onboarding/bloc/category/category_cubit.dart';
import 'package:bloc_onboarding/bloc/salon/salon_list_cubit.dart';
import 'package:bloc_onboarding/repositories/salon_repository.dart';
import 'package:bloc_onboarding/screens/AddServices.dart';
import 'package:bloc_onboarding/screens/category_screen.dart';
import 'package:bloc_onboarding/services/language_listener.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _service(int id, String name, int price, int minutes) => {
      'id': id,
      'displayName': name,
      'priceMinor': price * 100,
      'durationMin': minutes,
    };

final _catalog = {
  'categories': [
    {
      'id': 1,
      'displayName': 'Hair',
      'services': [_service(100, 'Hair Wash', 150, 15)],
      'subCategories': [
        {
          'id': 11,
          'displayName': 'Haircut & Styling',
          'services': [
            _service(101, "Women's Haircut", 499, 45),
            {
              ..._service(102, 'Kids Haircut', 299, 30),
              'description': 'For children under twelve years of age',
              'commissionEnabled': true,
              'commissionType': 'percentage',
              'commissionPercentage': 10,
            },
          ],
        },
        {'id': 12, 'displayName': 'Hair Colour', 'services': <dynamic>[]},
      ],
    },
    {
      'id': 2,
      'displayName': "Men's Grooming",
      'services': <dynamic>[],
      'subCategories': [
        {
          'id': 21,
          'displayName': 'Beard',
          'services': [_service(201, 'Beard Trim', 120, 15)],
        },
      ],
    },
    {
      'id': 3,
      'displayName': 'Nails and Hand Care',
      'services': <dynamic>[],
      'subCategories': <dynamic>[],
    },
  ],
};

// What the server returns as the salon's branches, and every path requested.
var _branches = <Map<String, dynamic>>[];
final _requestedPaths = <String>[];

final _client = MockClient((request) async {
  _requestedPaths.add(request.url.path);
  final data = request.url.path.endsWith('/branches/10/services')
      ? _catalog
      : [
          {
            'id': 1,
            'name': 'Test Salon',
            'branches': _branches,
          },
        ];
  return http.Response(
    jsonEncode({'success': true, 'data': data}),
    200,
    headers: {'content-type': 'application/json'},
  );
});

// The loaders animate forever, so pumpAndSettle would never return.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void _catalogTest(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (tester) {
    return http.runWithClient(() async {
      tester.view.physicalSize = const Size(780, 2600);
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
          child: const MaterialApp(home: CategoryScreen()),
        ),
      );
      await _settle(tester);
      await body(tester);
    }, () => _client);
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'user_token': 'test'});
    _branches = [
      {'id': 10, 'name': 'Main Branch'},
    ];
    _requestedPaths.clear();
  });

  _catalogTest('the first category opens with every service showing',
      (tester) async {
    expect(find.text('Haircut & Styling'), findsOneWidget);
    expect(find.text('Hair Wash'), findsOneWidget);
    expect(find.text("Women's Haircut"), findsOneWidget);
    expect(find.text('Kids Haircut'), findsOneWidget);
    expect(find.text('Beard Trim'), findsNothing);
  });

  _catalogTest('tapping a category shows only its services', (tester) async {
    await tester.tap(find.text("Men's Grooming"));
    await _settle(tester);
    expect(find.text('Beard'), findsOneWidget);
    expect(find.text('Beard Trim'), findsOneWidget);
    expect(find.text('Hair Wash'), findsNothing);

    await tester.ensureVisible(find.text('Nails and Hand Care'));
    await tester.tap(find.text('Nails and Hand Care'));
    await _settle(tester);
    expect(find.text('No subcategories added yet'), findsOneWidget);
    expect(find.text('Add Subcategory'), findsOneWidget);
  });

  _catalogTest('search finds services in every category', (tester) async {
    await tester.enterText(find.byType(TextField), 'beard');
    await _settle(tester);
    expect(find.text('Beard Trim'), findsOneWidget);
    expect(find.text('Hair Wash'), findsNothing);

    // Picking a category leaves the search.
    await tester.tap(find.text('Hair'));
    await _settle(tester);
    expect(find.text('Hair Wash'), findsOneWidget);
    expect(find.text('Beard Trim'), findsNothing);
  });

  _catalogTest('Add Service and Add Subcategory open', (tester) async {
    await tester.ensureVisible(find.text('Add Subcategory'));
    await tester.tap(find.text('Add Subcategory'));
    await _settle(tester);
    expect(find.byType(Dialog), findsOneWidget);
    Navigator.of(tester.element(find.byType(Dialog))).pop();
    await _settle(tester);

    await tester.tap(find.text('Add Service'));
    await _settle(tester);
    expect(find.byType(AddServices), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('a salon without branches', () {
    setUp(() => _branches = []);

    _catalogTest('explains why and never uses the salon id as a branch',
        (tester) async {
      expect(find.text('No branches available'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);

      await tester.tap(find.text('Add Service'));
      await _settle(tester);
      expect(find.byType(AddServices), findsNothing);
      expect(tester.takeException(), isNull);
      expect(_requestedPaths.where((p) => p.contains('/branches/')), isEmpty);
    });

    _catalogTest('shows the catalog once a branch is available',
        (tester) async {
      _branches = [
        {'id': 10, 'name': 'Main Branch'},
      ];
      // What bottom_nav.dart calls on returning to the Catalog tab.
      tester
          .state<CategoryScreenState>(find.byType(CategoryScreen))
          .refreshFromCurrentSelection(tabBecameActive: true);
      await _settle(tester);
      expect(find.text('No branches available'), findsNothing);
      expect(find.text('Hair Wash'), findsOneWidget);
    });
  });
}
