import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mypetfit_app/config/app_share.dart';
import 'package:mypetfit_app/config/app_version.dart';
import 'package:mypetfit_app/config/routes.dart';
import 'package:mypetfit_app/config/theme.dart';
import 'package:mypetfit_app/models/pending_auth_action.dart';
import 'package:mypetfit_app/providers/auth_provider.dart';
import 'package:mypetfit_app/providers/pet_info_provider.dart';
import 'package:mypetfit_app/providers/quiz_provider.dart';
import 'package:mypetfit_app/providers/theme_provider.dart';
import 'package:mypetfit_app/screens/account/account_screen.dart';
import 'package:mypetfit_app/services/app_sharer.dart';
import 'package:mypetfit_app/widgets/sign_in_prompt.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<ShareParams> sent;
  setUp(() {
    sent = [];
    AppSharer.sendParams = (params) async => sent.add(params);
  });

  // First: rootBundle caches loads, and a load first made inside a
  // testWidgets fake clock never completes outside it.
  group('version label', () {
    test('reads the version name from pubspec text', () {
      expect(AppVersion.parse('name: x\nversion: 1.1.0+6\n'), '1.1.0');
      expect(AppVersion.parse('name: x\n'), isNull);
    });

    test('matches the version in pubspec.yaml', () async {
      AppVersion.resetForTest();
      final declared = RegExp(
        r'^version:\s*([0-9.]+)',
        multiLine: true,
      ).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
      expect(await AppVersion.load(), declared);
    });

    test('never shows a guessed version', () {
      expect(
        appVersionLabel('1.1.0'),
        'MyPetFit v1.1.0 · Made with care for pets',
      );
      expect(appVersionLabel(null), 'MyPetFit · Made with care for pets');
    });
  });

  group('share message', () {
    test('carries the app name and the Play listing', () {
      final text = AppShareConfig.message(appStore: '');
      expect(text, contains('MyPetFit'));
      expect(
        text,
        contains(
          'https://play.google.com/store/apps/details?id=com.mypetfit.in',
        ),
      );
      expect(text, isNot(contains('apps.apple.com')));
    });

    test('adds the App Store link only when one is configured', () {
      expect(
        AppShareConfig.message(appStore: 'https://apps.apple.com/app/id1'),
        contains('iPhone: https://apps.apple.com/app/id1'),
      );
      // Anything that is not an App Store link is ignored, not shared.
      expect(
        AppShareConfig.message(appStore: 'https://example.com/fake'),
        isNot(contains('example.com')),
      );
    });

    test('no App Store link is built in', () {
      expect(AppShareConfig.appStoreUrl, isEmpty);
    });
  });

  group('AppSharer', () {
    test('a second share while one is open does nothing', () async {
      final gate = Completer<void>();
      AppSharer.sendParams = (params) async {
        sent.add(params);
        await gate.future;
      };

      final first = AppSharer.share();
      expect(AppSharer.isOpen, isTrue);
      expect(await AppSharer.share(), isFalse);
      gate.complete();
      expect(await first, isTrue);

      expect(sent, hasLength(1));
      expect(AppSharer.isOpen, isFalse);
    });

    test('a failed share does not leave the sharer locked', () async {
      AppSharer.sendParams = (_) async => throw StateError('no sheet');
      await expectLater(AppSharer.share(), throwsStateError);
      expect(AppSharer.isOpen, isFalse);
    });
  });

  test('sharing the app is never treated as Save report', () {
    expect(
      PendingAuthAction.keepsGuestData(
        const PendingAuthAction.shareApp(destination: AppRoutes.account),
      ),
      isFalse,
    );
  });

  group('Share MyPetFit on the Account screen', () {
    Future<AuthProvider> session({required bool guest}) async {
      SharedPreferences.setMockInitialValues({
        'onboarding_complete': true,
        'auth_state': jsonEncode(
          guest
              ? {'isSignedIn': false, 'isGuest': true}
              : {'isSignedIn': true, 'isGuest': false, 'uid': 'u1'},
        ),
      });
      final auth = AuthProvider();
      await auth.init();
      return auth;
    }

    Widget host(AuthProvider auth) {
      final router = GoRouter(
        initialLocation: AppRoutes.account,
        routes: [
          GoRoute(
            path: AppRoutes.account,
            builder: (_, _) => const AccountScreen(),
          ),
          for (final path in [AppRoutes.signIn, AppRoutes.signUp])
            GoRoute(
              path: path,
              builder: (_, _) => Scaffold(body: Text('PAGE $path')),
            ),
        ],
      );
      return MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: auth),
          ChangeNotifierProvider(create: (_) => PetInfoProvider()),
          ChangeNotifierProvider(create: (_) => QuizProvider()),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      );
    }

    Future<void> tapShare(WidgetTester tester) async {
      final row = find.text('Share MyPetFit');
      await tester.scrollUntilVisible(row, 80);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    testWidgets('a guest sees the row and is asked to sign in', (tester) async {
      final auth = await session(guest: true);
      await tester.pumpWidget(host(auth));
      await tester.pump();

      await tapShare(tester);

      expect(find.text('Sign in to share MyPetFit'), findsOneWidget);
      expect(find.text('Log in'), findsOneWidget);
      expect(find.text('Sign up'), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);
      expect(sent, isEmpty);
    });

    testWidgets('Log in remembers the share for after sign-in', (tester) async {
      final auth = await session(guest: true);
      await tester.pumpWidget(host(auth));
      await tester.pump();

      await tapShare(tester);
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();

      final pending = auth.pendingAction!;
      expect(pending.shareApp, isTrue);
      expect(pending.destination, AppRoutes.account);
      expect(pending.reportExport, isNull);
      expect(PendingAuthAction.keepsGuestData(pending), isFalse);
      expect(find.text('PAGE ${AppRoutes.signIn}'), findsOneWidget);
      expect(sent, isEmpty);
    });

    testWidgets('Not now returns to the Account screen, nothing shared', (
      tester,
    ) async {
      final auth = await session(guest: true);
      await tester.pumpWidget(host(auth));
      await tester.pump();

      await tapShare(tester);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();

      expect(find.byType(SignInPromptSheet), findsNothing);
      expect(find.byType(AccountScreen), findsOneWidget);
      expect(auth.pendingAction, isNull);
      expect(sent, isEmpty);
    });

    testWidgets('an account shares straight away, once', (tester) async {
      final auth = await session(guest: false);
      await tester.pumpWidget(host(auth));
      await tester.pump();

      await tapShare(tester);

      expect(find.byType(SignInPromptSheet), findsNothing);
      expect(sent, hasLength(1));
      expect(sent.single.text, AppShareConfig.message());
      expect(sent.single.files, isNull);
    });
  });
}
