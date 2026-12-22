import 'dart:convert';

import 'package:bloc_onboarding/services/stylist_branch_selection.dart';
import 'package:bloc_onboarding/services/user_role_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _roles = [
  {'id': 2, 'code': 'app_user', 'branchId': null},
  {'id': 8, 'code': 'salon_owner', 'branchId': 2},
  {'id': 386, 'code': 'salon_owner', 'branchId': 104},
];

Map<String, dynamic> _owner() => {
      'roles': _roles,
      'userBranches': [],
      'salons': [
        {
          'id': 1,
          'branches': [
            {
              'id': 2,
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
          'branches': [
            {
              'id': 104,
              'role': {
                'id': 386,
                'code': 'salon_owner',
                'permissions': [
                  {'code': 'bookings.view'},
                  {'key': 'clients.view'},
                  'catalog.view',
                ],
              },
            },
          ],
        },
      ],
    };

Future<void> _switch(int salonId, int branchId) =>
    StylistBranchSelectionStore.save(
      salonId: salonId,
      branchId: branchId,
      salonName: 'Salon $salonId',
      branchName: 'Branch $branchId',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final session = UserRoleSession.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    StylistBranchSelectionStore.selectionNotifier.value =
        const StylistBranchSelection();
    final user = _owner();
    await session.persistUserRoles(user);
    await session.persistUserSalons(user);
    await session.persistUserPermissions(user);
  });

  test('two-salon owner switches role and permissions with no staff assignment',
      () async {
    final prefs = await SharedPreferences.getInstance();
    await _switch(1, 2);
    expect(prefs.getInt('primary_role_id'), 8);
    expect(await session.loadPermissions(branchId: 2), {'bookings.view'});

    await _switch(102, 104);
    expect(prefs.getInt('selected_salon_id'), 102);
    expect(prefs.getInt('selected_branch_id'), 104);
    expect(prefs.getInt('primary_role_id'), 386);
    expect(prefs.getString('primary_role_code'), 'salon_owner');
    expect(await session.loadPermissions(branchId: 104),
        {'bookings.view', 'clients.view', 'catalog.view'});

    await _switch(1, 2);
    expect(prefs.getInt('primary_role_id'), 8);
    expect(await session.loadPermissions(branchId: 2), {'bookings.view'});
  });

  test('nested role wins over a conflicting top-level role', () async {
    final user = _owner();
    user['roles'] = [
      {'id': 999, 'code': 'salon_owner', 'branchId': 104},
    ];
    await session.persistUserRoles(user);
    await _switch(102, 104);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('primary_role_id'), 386);
  });

  test('unknown branch clears previous role instead of using first owner',
      () async {
    await _switch(102, 104);
    await _switch(999, 999);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('primary_role_id'), isNull);
    expect(await session.loadPermissions(branchId: 999), isEmpty);
  });

  test('an explicitly empty branch permission list stays denied', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        UserRoleSession.branchPermissionsJsonKey, jsonEncode({'104': []}));
    await _switch(102, 104);
    expect(await session.loadPermissions(branchId: 104), isEmpty);
  });

  test('old cache missing selected branch recovers from its nested role',
      () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        UserRoleSession.branchPermissionsJsonKey,
        jsonEncode({
          '2': ['bookings.view']
        }));
    await _switch(102, 104);
    expect(await session.loadPermissions(branchId: 104),
        {'bookings.view', 'clients.view', 'catalog.view'});
  });

  test('workspace picker scopes the owner role to the restored branch',
      () async {
    await _switch(102, 104);
    await session.persistPrimaryRole(roleId: 8, roleCode: 'salon_owner');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('primary_role_id'), 386);
  });

  test('role refresh keeps the selected branch role', () async {
    await _switch(102, 104);
    await session.markWorkspaceConfirmed();
    await session.persistUserRoles({'roles': _roles});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('primary_role_id'), 386);
  });
}
