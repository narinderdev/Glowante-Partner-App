import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';

import '../utils/api_service.dart';

class UserRoleSession {
  UserRoleSession._();

  static final UserRoleSession instance = UserRoleSession._();

  static const int ownerRoleId = 2;
  static const int receptionistRoleId = 4;
  static const int stylistRoleId = 5;
  static const int staffRoleId = 6;

  static const String ownerRoleCode = 'salon_owner';
  static const String receptionistRoleCode = 'salon_receptionist';
  static const String stylistRoleCode = 'salon_stylist';
  static const String staffRoleCode = 'salon_staff';

  static const String _roleIdsKey = 'user_role_ids';
  static const String _roleCodesKey = 'user_role_codes';
  static const String _roleLabelsKey = 'user_role_labels';
  static const String _primaryRoleIdKey = 'primary_role_id';
  static const String _primaryRoleCodeKey = 'primary_role_code';
  static const String _primaryRoleLabelKey = 'primary_role_label';
  static const String _stylistSalonsJsonKey = 'stylist_user_salons_json';
  static const String _stylistUserBranchesJsonKey =
      'stylist_user_branches_json';
  static const String branchPermissionsJsonKey = 'user_branch_permissions_json';
  static const String _workspaceConfirmedKey = 'workspace_confirmed';

  // Tracks whether the user has actually confirmed a workspace (tapped
  // Continue on the Choose Role/Workspace screen, or auto-continued
  // through it when there was only one option) — distinct from
  // primaryRoleCode/Id, which persistUserRoles sets to a best-guess default
  // at login time regardless of whether the user has confirmed anything.
  // Reset explicitly at fresh login (not inside persistUserRoles itself,
  // since that's also called by the mid-session role refresh used by
  // "Change Workspace" visibility, which must not undo a confirmation).
  Future<void> resetWorkspaceConfirmation() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_workspaceConfirmedKey, false);
  }

  Future<void> markWorkspaceConfirmed() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_workspaceConfirmedKey, true);
  }

  Future<bool> isWorkspaceConfirmed() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_workspaceConfirmedKey) ?? false;
  }

  static bool usesStylistShellForUser(Map<String, dynamic>? user) {
    final roles = user?['roles'];
    if (roles is! List) return false;

    final codes = <String>{};

    for (final role in roles) {
      // Two shapes seen from the backend: role objects ({id, code, label})
      // and, more recently, a flat list of role-code strings. Match on
      // `code` only, never `id` — role ids are not stable/global (e.g. a
      // salon-scoped role like salon_stylist gets its own per-salon id),
      // and the generic "app_user" role has been observed with id 2, the
      // same as the hardcoded ownerRoleId constant — matching by id alone
      // would misidentify a plain app_user as the owner.
      if (role is Map) {
        final code = Map<String, dynamic>.from(role)['code']
            ?.toString()
            .trim()
            .toLowerCase();
        if (code != null && code.isNotEmpty) codes.add(code);
      } else if (role is String) {
        final code = role.trim().toLowerCase();
        if (code.isNotEmpty) codes.add(code);
      }
    }

    if (codes.contains(ownerRoleCode)) {
      return false;
    }

    return codes.contains(stylistRoleCode) ||
        codes.contains(staffRoleCode) ||
        codes.contains(receptionistRoleCode);
  }

  Future<void> persistUserRoles(Map<String, dynamic>? user) async {
    final prefs = await SharedPreferences.getInstance();
    final roles = user?['roles'];

    if (roles is! List) {
      await prefs.remove(_roleIdsKey);
      await prefs.remove(_roleCodesKey);
      await prefs.remove(_roleLabelsKey);
      await prefs.remove(_primaryRoleIdKey);
      await prefs.remove(_primaryRoleCodeKey);
      await prefs.remove(_primaryRoleLabelKey);
      return;
    }

    final roleIds = <String>[];
    final roleCodes = <String>[];
    final roleLabels = <String>[];

    for (final role in roles) {
      // Two shapes seen from the backend: role objects ({id, code, label})
      // and, more recently, a flat list of role-code strings — the latter
      // has no id/label, just the code.
      if (role is Map) {
        final map = Map<String, dynamic>.from(role);
        final id = _asInt(map['id']);
        final code = map['code']?.toString().trim();
        final label = map['label']?.toString().trim();

        if (id != null) {
          roleIds.add(id.toString());
        }
        if (code != null && code.isNotEmpty) {
          roleCodes.add(code);
        }
        if (label != null && label.isNotEmpty) {
          roleLabels.add(label);
        }
      } else if (role is String) {
        final code = role.trim();
        if (code.isNotEmpty) roleCodes.add(code);
      }
    }

    // Resolve the primary role from codes alone, not ids — role ids are
    // not stable/global (a salon-scoped role like salon_stylist gets its
    // own per-salon id), and the generic "app_user" role has been
    // observed with id 2, the same as the hardcoded ownerRoleId constant.
    // Deriving primaryRoleCode from primaryRoleId (as this used to) let
    // that collision misidentify a plain app_user as the owner.
    final primaryRoleCode = _resolvePrimaryRoleCode(roleCodes);

    // Resolved directly against the original `roles` entries — each role's
    // id/code/label are correctly correlated there — instead of matching
    // an index across roleIds/roleCodes/roleLabels. Those three lists are
    // each only appended to when their own field is present, so a role
    // missing just one field (e.g. no label) desyncs every later role's
    // position across the three lists; that previously misidentified the
    // primary role's id and (in loadPrimaryRoleLabel, which did its own
    // index matching against roleLabels) its label too — e.g. showing
    // "App User" for a salon owner whose role entry happened to sit past
    // the desync point.
    int? primaryRoleId;
    String? primaryRoleLabel;
    if (primaryRoleCode != null) {
      for (final role in roles) {
        if (role is! Map) continue;
        final map = Map<String, dynamic>.from(role);
        final code = map['code']?.toString().trim().toLowerCase();
        if (code != primaryRoleCode) continue;
        primaryRoleId ??= _asInt(map['id']);
        final label = map['label']?.toString().trim();
        if (label != null && label.isNotEmpty) {
          primaryRoleLabel = label;
          break;
        }
      }
    }
    primaryRoleId ??= roleIds.isEmpty ? null : int.tryParse(roleIds.first);

    await prefs.setStringList(_roleIdsKey, roleIds);
    await prefs.setStringList(_roleCodesKey, roleCodes);
    await prefs.setStringList(_roleLabelsKey, roleLabels);

    if (primaryRoleId != null) {
      await prefs.setInt(_primaryRoleIdKey, primaryRoleId);
    } else {
      await prefs.remove(_primaryRoleIdKey);
    }

    if (primaryRoleCode != null && primaryRoleCode.isNotEmpty) {
      await prefs.setString(_primaryRoleCodeKey, primaryRoleCode);
    } else {
      await prefs.remove(_primaryRoleCodeKey);
    }

    if (primaryRoleLabel != null && primaryRoleLabel.isNotEmpty) {
      await prefs.setString(_primaryRoleLabelKey, primaryRoleLabel);
    } else {
      await prefs.remove(_primaryRoleLabelKey);
    }
    final salonId = prefs.getInt('selected_salon_id');
    final branchId = prefs.getInt('selected_branch_id');
    if (salonId != null && branchId != null) {
      await selectBranchRole(salonId: salonId, branchId: branchId);
    }
  }

  Future<void> persistUserSalons(Map<String, dynamic>? user) async {
    final prefs = await SharedPreferences.getInstance();
    final salons = user?['salons'];
    if (salons is! List) {
      await prefs.remove(_stylistSalonsJsonKey);
      return;
    }
    await prefs.setString(_stylistSalonsJsonKey, jsonEncode(salons));
  }

  Future<void> persistUserBranches(Map<String, dynamic>? user) async {
    final prefs = await SharedPreferences.getInstance();
    final userBranches = user?['userBranches'];
    if (userBranches is! List) {
      await prefs.remove(_stylistUserBranchesJsonKey);
      return;
    }
    await prefs.setString(
        _stylistUserBranchesJsonKey, jsonEncode(userBranches));
  }

  Future<void> persistUserPermissions(Map<String, dynamic>? user) async {
    final prefs = await SharedPreferences.getInstance();
    final permissionsByBranch = <String, Set<String>>{};

    void addPermissions(dynamic branchIdValue, dynamic rawPermissions) {
      final branchId = _asInt(branchIdValue);
      if (branchId == null || rawPermissions is! List) return;
      final bucket =
          permissionsByBranch.putIfAbsent('$branchId', () => <String>{});
      for (final permission in rawPermissions) {
        final code = _permissionCode(permission);
        if (code != null && code.isNotEmpty) bucket.add(code);
      }
    }

    final salons = user?['salons'];
    if (salons is List) {
      for (final salonEntry in salons) {
        if (salonEntry is! Map) continue;
        final salon = Map<String, dynamic>.from(salonEntry);
        final branches = salon['branches'];
        if (branches is! List) continue;
        for (final branchEntry in branches) {
          if (branchEntry is! Map) continue;
          final branch = Map<String, dynamic>.from(branchEntry);
          final role = branch['role'];
          final roleMap = role is Map ? Map<String, dynamic>.from(role) : null;
          addPermissions(branch['id'] ?? branch['branchId'],
              roleMap?['permissions'] ?? branch['permissions']);
        }
      }
    }

    final userBranches = user?['userBranches'];
    if (userBranches is List) {
      for (final branchEntry in userBranches) {
        if (branchEntry is! Map) continue;
        final branch = Map<String, dynamic>.from(branchEntry);
        final role = branch['role'];
        final roleMap = role is Map ? Map<String, dynamic>.from(role) : null;
        final nestedBranch = branch['branch'];
        final nestedBranchMap =
            nestedBranch is Map ? Map<String, dynamic>.from(nestedBranch) : {};
        addPermissions(
          branch['branchId'] ??
              nestedBranchMap['id'] ??
              nestedBranchMap['branchId'] ??
              branch['id'],
          roleMap?['permissions'] ?? branch['permissions'],
        );
      }
    }

    if (permissionsByBranch.isEmpty) {
      await prefs.remove(branchPermissionsJsonKey);
      return;
    }

    await prefs.setString(
      branchPermissionsJsonKey,
      jsonEncode(
        permissionsByBranch.map(
          (branchId, permissions) => MapEntry(branchId, permissions.toList()),
        ),
      ),
    );
  }

  /// Resolve the current workspace role within the selected salon and branch.
  Future<Map<String, dynamic>?> _loadBranchRole({
    required int salonId,
    required int branchId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final code = prefs.getString(_primaryRoleCodeKey)?.trim().toLowerCase();
    for (final salon in await loadUserSalons()) {
      if (_asInt(salon['id'] ?? salon['salonId']) != salonId) continue;
      final branches = salon['branches'];
      if (branches is! List) continue;
      for (final branch in branches.whereType<Map>()) {
        if (_asInt(branch['id'] ?? branch['branchId']) != branchId) continue;
        final role = branch['role'];
        if (role is Map &&
            (code == null || role['code']?.toString().toLowerCase() == code)) {
          return Map<String, dynamic>.from(role);
        }
      }
    }
    return null;
  }

  Future<void> selectBranchRole({
    required int salonId,
    required int? branchId,
  }) async {
    final role = branchId == null
        ? null
        : await _loadBranchRole(salonId: salonId, branchId: branchId);
    final prefs = await SharedPreferences.getInstance();
    final id = _asInt(role?['id']);
    if (id == null) {
      await prefs.remove(_primaryRoleIdKey);
    } else {
      await prefs.setInt(_primaryRoleIdKey, id);
    }
    // The workspace code controls the shell; switching salons must not turn
    // a staff workspace into an owner workspace (or vice versa).
    final label = role?['label']?.toString().trim();
    if (label == null || label.isEmpty) {
      await prefs.remove(_primaryRoleLabelKey);
    } else {
      await prefs.setString(_primaryRoleLabelKey, label);
    }
  }

  Future<bool> hasPersistedPermissions() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.containsKey(branchPermissionsJsonKey);
  }

  Future<String> loadPrimaryRoleLabel() async {
    final prefs = await SharedPreferences.getInstance();

    // Persisted directly against the primary role's own entry at
    // persistUserRoles() time — see the comment there. Falls through to the
    // old index-matching below only for a session persisted before this
    // key existed.
    final directLabel = prefs.getString(_primaryRoleLabelKey)?.trim();
    if (directLabel != null && directLabel.isNotEmpty) {
      return directLabel;
    }

    final roleLabels = prefs.getStringList(_roleLabelsKey) ?? const <String>[];
    final roleIds = prefs.getStringList(_roleIdsKey) ?? const <String>[];
    final roleCodes = prefs.getStringList(_roleCodesKey) ?? const <String>[];
    final primaryRoleId = prefs.getInt(_primaryRoleIdKey);
    final primaryRoleCode =
        prefs.getString(_primaryRoleCodeKey)?.trim().toLowerCase();

    if (roleLabels.isEmpty) {
      return '';
    }

    if (primaryRoleId != null) {
      final primaryIdString = primaryRoleId.toString();
      for (var index = 0; index < roleLabels.length; index++) {
        if (index < roleIds.length && roleIds[index] == primaryIdString) {
          final label = roleLabels[index].trim();
          if (label.isNotEmpty) {
            return label;
          }
        }
      }
    }

    if (primaryRoleCode != null && primaryRoleCode.isNotEmpty) {
      for (var index = 0; index < roleLabels.length; index++) {
        if (index < roleCodes.length &&
            roleCodes[index].trim().toLowerCase() == primaryRoleCode) {
          final label = roleLabels[index].trim();
          if (label.isNotEmpty) {
            return label;
          }
        }
      }
    }

    return roleLabels.first.trim();
  }

  // Every distinct role label the user holds across all their salons/
  // branches (e.g. someone who's Salon Owner on one branch and Salon
  // Stylist on another gets both, once each) — for showing the full set
  // of roles on the Profile tab, as opposed to loadPrimaryRoleLabel's
  // single current-workspace role.
  Future<List<String>> loadDistinctRoleLabels() async {
    final prefs = await SharedPreferences.getInstance();
    final roleLabels = prefs.getStringList(_roleLabelsKey) ?? const <String>[];
    final primaryLabel = await loadPrimaryRoleLabel();

    final seen = <String>{};
    final distinct = <String>[];

    void addIfNew(String label) {
      final trimmed = label.trim();
      if (trimmed.isEmpty) return;
      final key = trimmed.toLowerCase();
      if (seen.add(key)) distinct.add(trimmed);
    }

    addIfNew(primaryLabel);
    for (final label in roleLabels) {
      addIfNew(label);
    }

    return distinct;
  }

  Future<Set<String>> loadPermissions({int? branchId}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(branchPermissionsJsonKey);
    if (raw == null || raw.trim().isEmpty) {
      if (branchId == null) return <String>{};
      return _loadUncachedBranchPermissions(branchId);
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String>{};

      if (branchId != null) {
        if (decoded.containsKey('$branchId')) {
          return _permissionsFromList(decoded['$branchId']);
        }
        return _loadUncachedBranchPermissions(branchId);
      }

      final allPermissions = <String>{};
      for (final value in decoded.values) {
        allPermissions.addAll(_permissionsFromList(value));
      }
      return allPermissions;
    } catch (_) {
      return <String>{};
    }
  }

  Future<Set<String>> _loadUncachedBranchPermissions(int branchId) async {
    final prefs = await SharedPreferences.getInstance();
    final salonId = prefs.getInt('selected_salon_id');
    if (salonId == null) return <String>{};
    final role = await _loadBranchRole(salonId: salonId, branchId: branchId);
    final raw = role?['permissions'];
    if (raw is! List) return <String>{};
    return raw.map(_permissionCode).whereType<String>().toSet();
  }

  Future<bool> hasPermission(String permission, {int? branchId}) async {
    final permissions = await loadPermissions(branchId: branchId);
    return permissions.contains(permission);
  }

  Future<bool> hasAnyPermission(
    Iterable<String> permissionCodes, {
    int? branchId,
  }) async {
    final permissions = await loadPermissions(branchId: branchId);
    return permissionCodes.any(permissions.contains);
  }

  // Best-effort reconstruction of the login-time `user['roles']` list from
  // what persistUserRoles cached, for screens (e.g. the "Change Workspace"
  // switcher) that need a role list but shouldn't re-hit the login API.
  // roleIds/roleLabels/roleCodes are appended together per role during
  // persistUserRoles, so they stay index-aligned for the common
  // {id, code, label} shape; the flat-string-code shape only ever
  // populates roleCodes, so pair by index only up to the shorter lists.
  Future<List<Map<String, dynamic>>> loadCachedRoleEntries() async {
    final prefs = await SharedPreferences.getInstance();
    final roleCodes = prefs.getStringList(_roleCodesKey) ?? const <String>[];
    final roleLabels = prefs.getStringList(_roleLabelsKey) ?? const <String>[];
    final roleIds = prefs.getStringList(_roleIdsKey) ?? const <String>[];

    return List.generate(roleCodes.length, (index) {
      final code = roleCodes[index];
      final label = index < roleLabels.length ? roleLabels[index] : '';
      final id = index < roleIds.length ? int.tryParse(roleIds[index]) : null;
      return <String, dynamic>{
        'id': id,
        'code': code,
        'label': label,
      };
    });
  }

  // Re-syncs the cached roles (user_role_codes/labels/ids, used by the
  // "Change Workspace" switcher) from the server. persistUserRoles only
  // ever runs at login, so a branch assignment made mid-session (e.g. an
  // owner assigning themselves as a stylist) never reaches the cache on
  // its own — this lets the Profile tab pick it up without a full logout.
  // Looks up the signed-in user's own entry in one of their salons' team
  // list, which already returns that member's full cross-salon roles.
  Future<bool> refreshCachedRolesFromServer() async {
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getInt('user_id');
    if (userId == null) {
      print('[RoleRefresh] no cached user_id, aborting');
      return false;
    }

    final salons = await loadUserSalons();
    print(
        '[RoleRefresh] userId=$userId cachedSalons=${salons.map((s) => s['id']).toList()}');
    for (final salon in salons) {
      final salonId = _asInt(salon['id']);
      if (salonId == null) continue;

      try {
        final response = await ApiService().getTeamMembersV2(
          salonId,
          status: 'active',
          pageSize: 100,
        );
        if (response['success'] != true) {
          print('[RoleRefresh] salon=$salonId request failed: $response');
          continue;
        }

        final data = response['data'];
        if (data is! Map) continue;
        final items = data['items'];
        if (items is! List) continue;

        final match = items.cast<dynamic>().firstWhere(
              (item) => item is Map && _asInt(item['userId']) == userId,
              orElse: () => null,
            );
        if (match is! Map) {
          print(
              '[RoleRefresh] salon=$salonId no item with userId=$userId in ${items.length} items');
          continue;
        }

        final roles = match['roles'];
        if (roles is! List) continue;

        print('[RoleRefresh] salon=$salonId matched roles=$roles');
        await persistUserRoles({'roles': roles});
        return true;
      } catch (error) {
        print('[RoleRefresh] salon=$salonId error=$error');
        continue;
      }
    }
    print('[RoleRefresh] no salon produced a match, cache unchanged');
    return false;
  }

  Future<List<Map<String, dynamic>>> loadUserSalons() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_stylistSalonsJsonKey);
    if (raw == null || raw.trim().isEmpty) {
      return const <Map<String, dynamic>>[];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const <Map<String, dynamic>>[];
      }
      return decoded
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<List<Map<String, dynamic>>> loadUserBranches() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_stylistUserBranchesJsonKey);
    if (raw == null || raw.trim().isEmpty) {
      return const <Map<String, dynamic>>[];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const <Map<String, dynamic>>[];
      }
      return decoded
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  /// Fetches this user's current branch assignments (roles, services,
  /// schedule) live, per salon they belong to — via the same
  /// getTeamMemberDetailV2 endpoint the owner-side Team Member Details
  /// screen uses to refresh a member's data — instead of [loadUserBranches]
  /// below, which is only ever as fresh as the last login.
  ///
  /// Returns entries in the flat shape ({branchId, branchName, schedules,
  /// services, ...}); an empty list on any failure (offline, no salons
  /// resolved, etc.) — callers should fall back to [loadUserBranches] then.
  Future<List<Map<String, dynamic>>> fetchFreshUserBranches() async {
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getInt('user_id');
    if (userId == null) return const [];

    final salons = await loadUserSalons();
    final salonIds = <int>{};
    for (final salon in salons) {
      final id = salon['id'];
      final parsed = id is int ? id : int.tryParse('$id');
      if (parsed != null) salonIds.add(parsed);
    }

    final freshBranches = <Map<String, dynamic>>[];
    await Future.wait(salonIds.map((salonId) async {
      try {
        final response =
            await ApiService().getTeamMemberDetailV2(salonId, userId);
        if (response['success'] != true) return;
        final data = response['data'];
        if (data is! Map) return;
        final payload = Map<String, dynamic>.from(data);

        // branches/userBranches are siblings of `profile` at the top level
        // of `data` — not nested inside it.
        final userBranches = payload['userBranches'];
        final branches = payload['branches'];
        final raw = (userBranches is List && userBranches.isNotEmpty)
            ? userBranches
            : branches;
        if (raw is List) {
          freshBranches.addAll(
            raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
          );
        }
      } catch (_) {
        // Leave this salon's branches out — callers fall back to cached
        // data when the overall result ends up empty.
      }
    }));

    return freshBranches;
  }

  Future<bool> usesStylistShell() async {
    final prefs = await SharedPreferences.getInstance();
    final roleCodes = prefs.getStringList(_roleCodesKey) ?? const <String>[];
    final primaryRoleCode =
        prefs.getString(_primaryRoleCodeKey)?.trim().toLowerCase();

    // Decided from codes only, never from the persisted numeric role ids
    // — those are not stable/global (a salon-scoped role like
    // salon_stylist gets its own per-salon id), and the generic
    // "app_user" role has been observed with id 2, the same as the
    // hardcoded ownerRoleId constant. Trusting primaryRoleId here used to
    // let that collision misidentify a plain app_user as the owner on
    // every app restart (persistUserRoles/_resolvePrimaryRoleCode are
    // already code-only; this just matches that here too).
    if (primaryRoleCode != null && primaryRoleCode.isNotEmpty) {
      if (primaryRoleCode == ownerRoleCode) return false;
      return primaryRoleCode == stylistRoleCode ||
          primaryRoleCode == staffRoleCode ||
          primaryRoleCode == receptionistRoleCode;
    }

    final normalizedCodes =
        roleCodes.map((code) => code.trim().toLowerCase()).toSet();
    if (normalizedCodes.contains(ownerRoleCode)) return false;
    return normalizedCodes.contains(stylistRoleCode) ||
        normalizedCodes.contains(staffRoleCode) ||
        normalizedCodes.contains(receptionistRoleCode);
  }

  Future<void> persistPrimaryRole({
    required int? roleId,
    required String? roleCode,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (roleId != null) {
      await prefs.setInt(_primaryRoleIdKey, roleId);
    } else {
      await prefs.remove(_primaryRoleIdKey);
    }

    final normalizedCode = roleCode?.trim().toLowerCase();
    if (normalizedCode != null && normalizedCode.isNotEmpty) {
      await prefs.setString(_primaryRoleCodeKey, normalizedCode);
    } else {
      await prefs.remove(_primaryRoleCodeKey);
    }
    final salonId = prefs.getInt('selected_salon_id');
    final branchId = prefs.getInt('selected_branch_id');
    if (salonId != null && branchId != null) {
      await selectBranchRole(salonId: salonId, branchId: branchId);
    }
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static String? _permissionCode(dynamic permission) {
    if (permission == null) return null;
    if (permission is String) return permission.trim();
    if (permission is Map) {
      final map = Map<String, dynamic>.from(permission);
      for (final key in const ['key', 'code', 'name']) {
        final value = map[key]?.toString().trim();
        if (value != null && value.isNotEmpty) return value;
      }
    }
    return permission.toString().trim();
  }

  static Set<String> _permissionsFromList(dynamic raw) {
    if (raw is! List) return <String>{};
    return raw
        .map((item) => item?.toString().trim() ?? '')
        .where((code) => code.isNotEmpty)
        .toSet();
  }

  static String? _resolvePrimaryRoleCode(List<String> roleCodes) {
    // Resolved from codes alone, never from a numeric role id — role ids
    // are not stable/global (a salon-scoped role like salon_stylist gets
    // its own per-salon id, e.g. observed as 10 instead of the hardcoded
    // 5), and the generic "app_user" role has been observed with id 2,
    // the same as the hardcoded ownerRoleId constant. Prefer any specific
    // role over the generic "app_user" placeholder, rather than just
    // taking whichever code happened to be listed first.
    final normalized =
        roleCodes.map((code) => code.trim().toLowerCase()).toList();
    if (normalized.contains(ownerRoleCode)) return ownerRoleCode;
    if (normalized.contains(stylistRoleCode)) return stylistRoleCode;
    if (normalized.contains(staffRoleCode)) return staffRoleCode;
    if (normalized.contains(receptionistRoleCode)) return receptionistRoleCode;

    return normalized.isEmpty ? null : normalized.first;
  }
}
