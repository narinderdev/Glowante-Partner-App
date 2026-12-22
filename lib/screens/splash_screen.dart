import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bloc_onboarding/screens/onboarding_screen.dart';
import 'package:bloc_onboarding/screens/bottom_nav.dart';
import 'package:bloc_onboarding/screens/stylist_bottom_nav.dart';
import 'package:bloc_onboarding/screens/UpdateProfileScreen.dart';
import 'package:bloc_onboarding/screens/role_selection_screen.dart';
import '../services/app_update_gate.dart';
import '../services/navigation_service.dart';
import '../services/push_notification_service.dart';
import '../services/stylist_branch_selection.dart';
import '../services/token_expiration_service.dart';
import '../services/user_role_session.dart';
import '../utils/api_service.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  bool isCircleExpanded = false;
  bool showGlowanteLogo = false;

  double flowerScale = 1.0;
  double flowerOpacity = 1.0;
  double logoOpacity = 0.0;
  double logoOffset = 100.0;

  @override
  void initState() {
    super.initState();
    startSplashSequence();
  }

  void startSplashSequence() async {
    await startSplashAnimation();
    if (!mounted) return;
    await Future.delayed(const Duration(milliseconds: 1000));
    if (!mounted) return;

    await _checkLoginStatus(); // 👈 check token after animation, always routes onward
    await _registerPushForReturningUser();

    // Gate on the minimum supported version (Firebase Remote Config) only
    // *after* routing to login/home/onboarding, as an overlay on top of
    // that screen — never blocks or interrupts the splash sequence itself.
    // Same shared gate the mid-session (any-screen) checks in MyApp use.
    unawaited(AppUpdateGate.instance.checkAndShowIfNeeded(appNavigatorKey));
  }

  // OTP verify registers the FCM token only at login. A user who is already
  // logged in never passes through it again, so without this call an app
  // update, a rotated token or a failed first sync leaves the backend without
  // a valid token and booking pushes silently stop. The OS shows its
  // permission prompt only while undecided. Runs after routing so the prompt
  // appears over the home screen, and never blocks startup.
  Future<void> _registerPushForReturningUser() async {
    final prefs = await SharedPreferences.getInstance();
    if ((prefs.getString('user_token') ?? '').isEmpty) return;
    unawaited(
      PushNotificationService.instance.requestPermissionAndRegisterToken(),
    );
  }

  Future<void> startSplashAnimation() async {
    await Future.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;
    setState(() => isCircleExpanded = true);

    await Future.delayed(const Duration(milliseconds: 1000));
    if (!mounted) return;
    setState(() {
      flowerScale = 1.8;
      flowerOpacity = 0.0;
    });

    await Future.delayed(const Duration(milliseconds: 800));
    if (!mounted) return;
    setState(() {
      showGlowanteLogo = true;
      logoOpacity = 1.0;
      logoOffset = 0.0;
    });

    await Future.delayed(const Duration(milliseconds: 1000));
  }

  // 👇 NEW: check login status
  Future<void> _checkLoginStatus() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    String? token = prefs.getString("user_token");

    if (token != null && token.isNotEmpty) {
      if (TokenExpirationService.isTokenExpired(token)) {
        final refreshedToken = await ApiService().getAuthToken();
        if (!mounted) return;

        if (refreshedToken.isNotEmpty) {
          token = refreshedToken;
        } else {
          final hasStoredSession =
              (prefs.getString("user_token") ?? '').isNotEmpty &&
                  (prefs.getString("refresh_token") ?? '').isNotEmpty;
          if (!hasStoredSession) {
            return;
          }

          debugPrint(
            '[Splash] Access token expired but refresh is unavailable; '
            'keeping cached session.',
          );
        }
      }
      final sessionToken = token;

      final bool storedFlag = prefs.getBool('profile_complete') ?? false;
      final String? storedFirstName =
          prefs.getString('first_name') ?? prefs.getString('firstName');
      final String? storedLastName =
          prefs.getString('last_name') ?? prefs.getString('lastName');
      final bool derivedComplete =
          (storedFirstName?.trim().isNotEmpty ?? false) &&
              (storedLastName?.trim().isNotEmpty ?? false);
      final bool profileComplete = storedFlag || derivedComplete;
      final bool usesStylistShell =
          await UserRoleSession.instance.usesStylistShell();

      // If the app was killed while the user was still sitting on the
      // Choose Workspace screen (verified OTP, but never actually tapped
      // Continue), land back on that picker instead of guessing a
      // workspace for them via usesStylistShell()'s best-guess default.
      final bool workspaceConfirmed =
          await UserRoleSession.instance.isWorkspaceConfirmed();
      if (!workspaceConfirmed) {
        final workspaceCount = await RoleSelectionScreen.cachedWorkspaceCount();
        if (workspaceCount > 1) {
          final roleEntries =
              await UserRoleSession.instance.loadCachedRoleEntries();
          final user = <String, dynamic>{
            'firstName': storedFirstName ?? '',
            'lastName': storedLastName ?? '',
            'phoneNumber': prefs.getString('phone_number') ?? '',
            'roles': roleEntries,
          };
          if (!mounted) return;
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => RoleSelectionScreen(
                token: sessionToken,
                user: user,
                profileComplete: profileComplete,
              ),
            ),
          );
          return;
        }
      }

      if (!mounted) return;
      if (profileComplete) {
        if (usesStylistShell) {
          await _logStylistBranchResponse();
        }
        await prefs.setBool('profile_complete', true);
        await prefs.setBool('profile_pending', false);
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => usesStylistShell
                ? const StylistBottomNav(tabIndex: 0)
                : const BottomNav(tabIndex: 0),
          ),
        );
      } else {
        await prefs.setBool('profile_pending', true);
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => UpdateUserProfileScreen(
              token: sessionToken,
              isStylist: usesStylistShell,
            ),
          ),
        );
      }
    } else {
      if (!mounted) return;
      // ❌ Not logged in → go to Onboarding
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => OnboardingScreen()),
      );
    }
  }

  int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is String) return int.tryParse(value);
    if (value is num) return value.toInt();
    return null;
  }

  Future<int?> _resolveStylistBranchId() async {
    final selected = await StylistBranchSelectionStore.load();
    if (selected.branchId != null) {
      return selected.branchId;
    }

    final userBranches = await UserRoleSession.instance.loadUserBranches();
    for (final rawEntry in userBranches) {
      final entry = Map<String, dynamic>.from(rawEntry);
      final rawBranch = entry['branch'];
      if (rawBranch is! Map) continue;

      final branch = Map<String, dynamic>.from(rawBranch);
      final branchId = _asInt(branch['id']);
      if (branchId != null) {
        return branchId;
      }
    }

    return null;
  }

  Future<void> _logStylistBranchResponse() async {
    try {
      final branchId = await _resolveStylistBranchId();
      if (branchId == null) {
        debugPrint('[SplashStylistBranch] No branch id found before home');
        return;
      }

      debugPrint(
        '[SplashStylistBranch] Calling branch details API before home for branchId=$branchId',
      );
      final response = await ApiService().getBranchDetail(branchId);
      debugPrint('[SplashStylistBranch] Response: $response');
    } catch (e) {
      debugPrint('[SplashStylistBranch] Error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 1500),
            width: isCircleExpanded ? screenWidth * 3 : 200,
            height: isCircleExpanded ? screenWidth * 3 : 200,
            decoration: const BoxDecoration(
              color: Colors.black,
              shape: BoxShape.circle,
            ),
          ),
          AnimatedOpacity(
            opacity: flowerOpacity,
            duration: const Duration(milliseconds: 1000),
            child: Center(
              child: Transform.scale(
                scale: flowerScale,
                child: Image.asset(
                  "assets/images/flower.png",
                  width: 150,
                  height: 150,
                ),
              ),
            ),
          ),
          if (showGlowanteLogo)
            AnimatedOpacity(
              opacity: logoOpacity,
              duration: const Duration(milliseconds: 1500),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 1500),
                transform: Matrix4.translationValues(0, logoOffset, 0),
                width: screenWidth * 0.6,
                child: Image.asset(
                  "assets/images/finallogo.png",
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Image.asset(
                    "assets/images/splash_logo.png",
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
