import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mypetfit_app/config/routes.dart';
import 'package:mypetfit_app/config/theme.dart';
import 'package:mypetfit_app/models/pending_auth_action.dart';
import 'package:mypetfit_app/models/score_result.dart';
import 'package:mypetfit_app/providers/auth_provider.dart';
import 'package:mypetfit_app/providers/cart_provider.dart';
import 'package:mypetfit_app/providers/pet_info_provider.dart';
import 'package:mypetfit_app/providers/quiz_provider.dart';
import 'package:mypetfit_app/screens/report/report_card_screen.dart';
import 'package:mypetfit_app/services/pending_action_effects.dart';
import 'package:mypetfit_app/widgets/sign_in_prompt.dart';
import 'support/network_image_stub.dart';

/// A guest's report PDF — "Share report with your vet" and "Print report" —
/// needs an account. The PDF they asked for opens after sign-in, from a copy
/// carried with the pending action; the guest's report itself is not moved
/// into the account, because only Save report does that.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(StubNetworkImages.install);

  final report = ScoreResult.calculate(
    rawScore: 64,
    minPossibleScore: 0,
    maxPossibleScore: 100,
    petId: 'p1',
  );

  PendingAuthAction exportAction(ReportExportKind kind) =>
      PendingAuthAction.exportReport(
        destination: AppRoutes.home,
        export: PendingReportExport(kind: kind, result: report),
      );

  group('the export action', () {
    test('is never treated as Save report', () {
      for (final kind in ReportExportKind.values) {
        expect(
          PendingAuthAction.keepsGuestData(exportAction(kind)),
          isFalse,
          reason: '$kind',
        );
      }
    });

    test('opens the captured report exactly once per run', () async {
      final opened = <PendingReportExport>[];
      final action = exportAction(ReportExportKind.share);

      expect(
        await completePendingExport(action, (e) async => opened.add(e)),
        isTrue,
      );
      expect(opened, hasLength(1));
      expect(opened.single.kind, ReportExportKind.share);
      expect(identical(opened.single.result, report), isTrue);
    });

    test('does nothing for any other pending action', () async {
      var calls = 0;
      for (final action in [
        const PendingAuthAction.open(AppRoutes.orders),
        const PendingAuthAction.addToCart(destination: '/shop', productId: 'x'),
        const PendingAuthAction.saveReport(
          destination: AppRoutes.report,
          identity: 'p1@x',
        ),
      ]) {
        expect(
          await completePendingExport(action, (_) async => calls++),
          isFalse,
        );
      }
      expect(calls, 0);
    });
  });

  group('report screen', () {
    Future<(AuthProvider, QuizProvider)> session({required bool guest}) async {
      SharedPreferences.setMockInitialValues({
        'onboarding_complete': true,
        'auth_state': jsonEncode(
          guest
              ? {'isSignedIn': false, 'isGuest': true}
              : {'isSignedIn': true, 'isGuest': false, 'uid': 'u1'},
        ),
        'quiz_state': jsonEncode({
          'history': [report.toJson()],
          'drafts': {},
        }),
      });
      final auth = AuthProvider();
      await auth.init();
      final quiz = QuizProvider();
      await quiz.init();
      quiz.bindPet('p1');
      return (auth, quiz);
    }

    Widget host(AuthProvider auth, QuizProvider quiz) {
      final router = GoRouter(
        initialLocation: AppRoutes.report,
        routes: [
          GoRoute(
            path: AppRoutes.report,
            builder: (_, _) =>
                ReportCardScreen(canPrint: () async => true),
          ),
          for (final path in [
            AppRoutes.signIn,
            AppRoutes.signUp,
            AppRoutes.home,
            AppRoutes.shop,
            AppRoutes.quiz,
            AppRoutes.reportHistory,
          ])
            GoRoute(
              path: path,
              builder: (_, _) => Scaffold(body: Text('PAGE $path')),
            ),
        ],
      );

      return MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: auth),
          ChangeNotifierProvider.value(value: quiz),
          ChangeNotifierProvider(create: (_) => PetInfoProvider()),
          ChangeNotifierProvider(create: (_) => CartProvider()),
        ],
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      );
    }

    Future<void> tapAction(WidgetTester tester, String label) async {
      final target = find.text(label);
      await tester.scrollUntilVisible(
        target,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(target);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(target);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('Share as a guest asks to sign in, with the PDF notice', (
      tester,
    ) async {
      final (auth, quiz) = await session(guest: true);
      await tester.pumpWidget(host(auth, quiz));
      await tester.pump(const Duration(seconds: 2));

      await tapAction(tester, 'Share report with your vet');

      expect(find.byType(SignInPromptSheet), findsOneWidget);
      expect(find.text('Sign in to download your report'), findsOneWidget);
      expect(find.text(kGuestReportExportNotice), findsOneWidget);
      expect(find.text(kGuestReportNotKeptNotice), findsNothing);
    });

    testWidgets('Log in remembers the export, and it is not Save report', (
      tester,
    ) async {
      final (auth, quiz) = await session(guest: true);
      await tester.pumpWidget(host(auth, quiz));
      await tester.pump(const Duration(seconds: 2));

      await tapAction(tester, 'Share report with your vet');
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();

      final pending = auth.pendingAction!;
      expect(pending.reportExport?.kind, ReportExportKind.share);
      expect(
        QuizProvider.identityOf(pending.reportExport!.result),
        QuizProvider.identityOf(report),
      );
      expect(pending.destination, AppRoutes.home);
      expect(pending.addProductId, isNull);
      expect(PendingAuthAction.keepsGuestData(pending), isFalse);
      expect(find.text('PAGE ${AppRoutes.signIn}'), findsOneWidget);
    });

    testWidgets('Not now leaves the report where it was', (tester) async {
      final (auth, quiz) = await session(guest: true);
      await tester.pumpWidget(host(auth, quiz));
      await tester.pump(const Duration(seconds: 2));

      await tapAction(tester, 'Share report with your vet');
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();

      expect(find.byType(SignInPromptSheet), findsNothing);
      expect(auth.pendingAction, isNull);
      expect(find.byType(ReportCardScreen), findsOneWidget);
      expect(quiz.assessmentHistory, hasLength(1));

      // And it can be asked for again.
      await tapAction(tester, 'Share report with your vet');
      expect(find.byType(SignInPromptSheet), findsOneWidget);
    });

    testWidgets('Print as a guest asks to sign in too', (tester) async {
      final (auth, quiz) = await session(guest: true);
      await tester.pumpWidget(host(auth, quiz));
      await tester.pump(const Duration(seconds: 2));

      await tapAction(tester, 'Print report');
      expect(find.text('Sign in to print your report'), findsOneWidget);

      await tester.tap(find.text('Sign up'));
      await tester.pumpAndSettle();
      expect(auth.pendingAction?.reportExport?.kind, ReportExportKind.print);
      expect(find.text('PAGE ${AppRoutes.signUp}'), findsOneWidget);
    });

    testWidgets('Save report still uses its own action', (tester) async {
      final (auth, quiz) = await session(guest: true);
      await tester.pumpWidget(host(auth, quiz));
      await tester.pump(const Duration(seconds: 2));

      await tapAction(tester, 'Save report to your account');
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();

      final pending = auth.pendingAction!;
      expect(pending.saveReportIdentity, QuizProvider.identityOf(report));
      expect(pending.reportExport, isNull);
      expect(PendingAuthAction.keepsGuestData(pending), isTrue);
    });

    testWidgets('an account is not asked to sign in', (tester) async {
      final (auth, quiz) = await session(guest: false);
      await tester.pumpWidget(host(auth, quiz));
      await tester.pump(const Duration(seconds: 2));

      expect(find.text('Save report to your account'), findsNothing);
      await tapAction(tester, 'Share report with your vet');
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(SignInPromptSheet), findsNothing);
      expect(auth.pendingAction, isNull);
    });
  });
}
