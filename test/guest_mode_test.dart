import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mypetfit_app/config/routes.dart';
import 'package:mypetfit_app/config/theme.dart';
import 'package:mypetfit_app/models/pending_auth_action.dart';
import 'package:mypetfit_app/providers/app_startup_provider.dart';
import 'package:mypetfit_app/providers/auth_provider.dart';
import 'package:mypetfit_app/providers/cart_provider.dart';
import 'package:mypetfit_app/providers/locale_provider.dart';
import 'package:mypetfit_app/providers/onboarding_provider.dart';
import 'package:mypetfit_app/providers/pet_info_provider.dart';
import 'package:mypetfit_app/providers/product_provider.dart';
import 'package:mypetfit_app/providers/quiz_provider.dart';
import 'package:mypetfit_app/providers/theme_provider.dart';
import 'package:mypetfit_app/providers/reminders_provider.dart';
import 'package:mypetfit_app/screens/account/account_screen.dart';
import 'package:mypetfit_app/screens/account/preferences_screens.dart';
import 'package:mypetfit_app/models/score_result.dart';
import 'package:mypetfit_app/screens/shop/product_detail_screen.dart';
import 'package:mypetfit_app/screens/shop/shop_screen.dart';
import 'package:mypetfit_app/services/pending_action_effects.dart';
import 'package:mypetfit_app/widgets/sign_in_prompt.dart';
import 'support/network_image_stub.dart';
import 'support/product_fixtures.dart';

/// A persisted guest session, as [AuthProvider] writes it.
Map<String, Object> _guestPrefs() => {
  'onboarding_complete': true,
  'auth_state': jsonEncode({'isSignedIn': false, 'isGuest': true}),
};

Future<AuthProvider> _guest() async {
  SharedPreferences.setMockInitialValues(_guestPrefs());
  final auth = AuthProvider();
  await auth.init();
  return auth;
}

/// Hosts a shop screen for a guest, with a stand-in sign-in page so the
/// prompt's "Log in" has somewhere to go.
Widget _shopHost({
  required AuthProvider auth,
  required CartProvider cart,
  required ProductProvider catalog,
  required String initial,
  QuizProvider? quiz,
}) {
  final router = GoRouter(
    initialLocation: initial,
    routes: [
      GoRoute(path: AppRoutes.shop, builder: (_, _) => const ShopScreen()),
      GoRoute(
        path: '${AppRoutes.productDetail}/:id',
        builder: (_, state) =>
            ProductDetailScreen(productId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.signIn,
        builder: (_, _) => const Scaffold(body: Text('SIGN IN PAGE')),
      ),
      GoRoute(
        path: AppRoutes.signUp,
        builder: (_, _) => const Scaffold(body: Text('SIGN UP PAGE')),
      ),
      GoRoute(
        path: AppRoutes.cart,
        builder: (_, _) => const Scaffold(body: Text('CART PAGE')),
      ),
    ],
  );

  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: auth),
      ChangeNotifierProvider.value(value: cart),
      ChangeNotifierProvider.value(value: catalog),
      ChangeNotifierProvider(create: (_) => quiz ?? QuizProvider()),
      ChangeNotifierProvider(create: (_) => PetInfoProvider()),
    ],
    child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(StubNetworkImages.install);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('guest session state', () {
    test('a fresh install is neither signed in nor a guest', () async {
      final auth = AuthProvider();
      await auth.init();
      expect(auth.isSignedIn, isFalse);
      expect(auth.isGuest, isFalse);
      expect(auth.isUnauthenticated, isTrue);
    });

    test(
      'continuing as a guest creates no account and survives a restart',
      () async {
        final auth = AuthProvider();
        await auth.init();
        await auth.continueAsGuest();

        expect(auth.isGuest, isTrue);
        expect(auth.isSignedIn, isFalse, reason: 'a guest is not a sign-in');
        expect(auth.userId, isEmpty, reason: 'no placeholder identity');

        final restarted = AuthProvider();
        await restarted.init();
        expect(restarted.isGuest, isTrue);
        expect(restarted.isSignedIn, isFalse);
      },
    );

    test('the persisted payload holds a flag and nothing that identifies '
        'anyone', () async {
      final auth = AuthProvider();
      await auth.init();
      await auth.continueAsGuest();

      final prefs = await SharedPreferences.getInstance();
      final stored =
          jsonDecode(prefs.getString('auth_state')!) as Map<String, dynamic>;
      expect(stored['isGuest'], isTrue);
      expect(stored['isSignedIn'], isFalse);
      expect(stored['email'], isEmpty);
      expect(stored['username'], isEmpty);
    });

    test('signing out ends guest mode and any pending action', () async {
      final auth = AuthProvider(endSession: () async {});
      await auth.init();
      await auth.continueAsGuest();
      auth.requestSignIn(const PendingAuthAction.open(AppRoutes.cart));

      await auth.signOut();

      expect(auth.isGuest, isFalse);
      expect(auth.pendingAction, isNull);
    });
  });

  group('pending action', () {
    test('is taken exactly once', () async {
      final auth = await _guest();
      auth.requestSignIn(const PendingAuthAction.open(AppRoutes.orders));

      expect(auth.takePendingAction()?.destination, AppRoutes.orders);
      expect(auth.takePendingAction(), isNull);
    });

    test('a newer request replaces the older one', () async {
      final auth = await _guest();
      auth.requestSignIn(const PendingAuthAction.open(AppRoutes.cart));
      auth.requestSignIn(const PendingAuthAction.open(AppRoutes.account));

      expect(auth.pendingAction?.destination, AppRoutes.account);
    });

    test('refuses a destination that is not an in-app path', () async {
      final auth = await _guest();
      auth.requestSignIn(const PendingAuthAction.open('//evil.example/x'));
      expect(auth.pendingAction, isNull);

      auth.requestSignIn(const PendingAuthAction.open('https://x.example'));
      expect(auth.pendingAction, isNull);
    });

    test('Not now clears it', () async {
      final auth = await _guest();
      auth.requestSignIn(const PendingAuthAction.open(AppRoutes.cart));
      auth.clearPendingAction();
      expect(auth.pendingAction, isNull);
    });
  });

  group('finishing a pending add after sign-in', () {
    test(
      'adds the tapped product once, however often it is replayed',
      () async {
        final cart = CartProvider();
        const action = PendingAuthAction.addToCart(
          destination: '/shop/product/gut-probiotic',
          productId: 'gut-probiotic',
        );

        final first = completePendingAdd(action, cart, testCatalog);
        final second = completePendingAdd(action, cart, testCatalog);

        expect(cart.quantityOf('gut-probiotic'), 1);
        expect(cart.totalItems, 1);
        expect(first, contains('Added'));
        expect(second, isNull);
      },
    );

    test('carries the chosen quantity', () {
      final cart = CartProvider();
      completePendingAdd(
        const PendingAuthAction.addToCart(
          destination: '/shop',
          productId: 'gut-probiotic',
          quantity: 3,
        ),
        cart,
        testCatalog,
      );
      expect(cart.quantityOf('gut-probiotic'), 3);
    });

    test('a product no longer in the catalogue is not added', () {
      final cart = CartProvider();
      final note = completePendingAdd(
        const PendingAuthAction.addToCart(
          destination: '/shop',
          productId: 'withdrawn',
        ),
        cart,
        testCatalog,
      );
      expect(cart.isEmpty, isTrue);
      expect(note, contains("Couldn't add"));
    });

    test('an action with nothing to add leaves the cart alone', () {
      final cart = CartProvider();
      expect(
        completePendingAdd(
          const PendingAuthAction.open(AppRoutes.orders),
          cart,
          testCatalog,
        ),
        isNull,
      );
      expect(cart.isEmpty, isTrue);
    });
  });

  group('routes a guest may enter', () {
    test('public browsing and their own assessment are open', () {
      for (final path in [
        AppRoutes.home,
        AppRoutes.shop,
        '${AppRoutes.productDetail}/calmx',
        AppRoutes.reportHistory,
        AppRoutes.report,
        AppRoutes.pastReport('pet@2026-01-01T00:00:00.000Z'),
        AppRoutes.consent,
        AppRoutes.petInfo,
        AppRoutes.quiz,
        AppRoutes.scoring,
        AppRoutes.terms,
        AppRoutes.privacy,
        AppRoutes.support,
        AppRoutes.signIn,
        AppRoutes.signUp,
        // Account tab and its device settings.
        AppRoutes.account,
        AppRoutes.inbox,
        AppRoutes.reminders,
        AppRoutes.language,
      ]) {
        expect(AppRoutes.guestCanVisit(path), isTrue, reason: path);
      }
    });

    test('cart, checkout, orders and account data are closed', () {
      for (final path in [
        AppRoutes.cart,
        AppRoutes.checkout,
        AppRoutes.orderSuccess,
        AppRoutes.orderTracking,
        AppRoutes.orders,
        AppRoutes.pets,
        AppRoutes.petProfile(0),
        AppRoutes.addresses,
        AppRoutes.ownerProfile,
        AppRoutes.ownerInfo,
        AppRoutes.deleteAccount,
        AppRoutes.startup,
      ]) {
        expect(AppRoutes.guestCanVisit(path), isFalse, reason: path);
      }
    });
  });

  group('router as a guest', () {
    late GoRouter router;

    Future<void> pumpApp(WidgetTester tester) async {
      final auth = await _guest();
      final onboarding = OnboardingProvider();
      await onboarding.init();
      final pets = PetInfoProvider();
      router = AppRoutes.build(
        authProvider: auth,
        onboardingProvider: onboarding,
        appStartupProvider: AppStartupProvider(),
        petInfoProvider: pets,
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider.value(value: pets),
            ChangeNotifierProvider(create: (_) => QuizProvider()),
            ChangeNotifierProvider(create: (_) => CartProvider()),
            ChangeNotifierProvider(create: (_) => LocaleProvider()),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ChangeNotifierProvider(create: (_) => RemindersProvider()),
            ChangeNotifierProvider<ProductProvider>(
              create: (_) => loadedTestCatalog(),
            ),
          ],
          child: MaterialApp.router(
            theme: AppTheme.light,
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
    }

    String location() => router.routerDelegate.currentConfiguration.uri.path;

    testWidgets('a restored guest lands on Home, not the front door', (
      tester,
    ) async {
      await pumpApp(tester);
      expect(location(), AppRoutes.home);
      expect(find.text('Welcome to MyPetFit'), findsOneWidget);
      expect(find.text('Our Products'), findsOneWidget);
    });

    testWidgets('account-only routes send a guest to sign in', (tester) async {
      await pumpApp(tester);
      for (final path in [
        AppRoutes.cart,
        AppRoutes.checkout,
        AppRoutes.orders,
        AppRoutes.pets,
        AppRoutes.addresses,
        AppRoutes.ownerProfile,
        AppRoutes.deleteAccount,
      ]) {
        router.go(path);
        await tester.pump();
        expect(location(), AppRoutes.signIn, reason: path);
      }
    });

    testWidgets('the bell opens Notifications with no sign-in prompt', (
      tester,
    ) async {
      await pumpApp(tester);
      await tester.tap(find.bySemanticsLabel('Notifications'));
      await tester.pumpAndSettle();

      // Pushed over Home, so the inbox screen is checked rather than the
      // base location.
      expect(find.byType(InboxScreen), findsOneWidget);
      expect(find.byType(SignInPromptSheet), findsNothing);
      // The inbox holds no account data; a guest sees its empty state.
      expect(find.text('Nothing here yet'), findsOneWidget);
    });

    testWidgets('the Account tab opens with no sign-in prompt', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byIcon(Icons.person_outline));
      await tester.pumpAndSettle();

      expect(location(), AppRoutes.account);
      expect(find.byType(SignInPromptSheet), findsNothing);
      expect(find.text('Guest'), findsOneWidget);
    });

    testWidgets('the header Account button opens with no sign-in prompt', (
      tester,
    ) async {
      await pumpApp(tester);
      await tester.tap(find.bySemanticsLabel('Account').first);
      await tester.pumpAndSettle();

      expect(location(), AppRoutes.account);
      expect(find.byType(SignInPromptSheet), findsNothing);
    });

    testWidgets('a guest can open Reminders and Language settings', (
      tester,
    ) async {
      await pumpApp(tester);
      for (final path in [AppRoutes.reminders, AppRoutes.language]) {
        router.go(path);
        await tester.pump();
        expect(location(), path, reason: path);
      }
    });

    testWidgets('a guest can open the shop and a product', (tester) async {
      await pumpApp(tester);
      router.go(AppRoutes.shop);
      await tester.pump();
      expect(location(), AppRoutes.shop);

      router.go('${AppRoutes.productDetail}/gut-probiotic');
      await tester.pump();
      expect(location(), '${AppRoutes.productDetail}/gut-probiotic');
    });

    testWidgets('the assessment asks for consent, then a pet, first', (
      tester,
    ) async {
      await pumpApp(tester);
      router.go(AppRoutes.quiz);
      await tester.pump();
      expect(location(), AppRoutes.consent);
    });
  });

  group('guest shop', () {
    testWidgets('shows "Our Products" rather than personalised picks', (
      tester,
    ) async {
      await tester.pumpWidget(
        _shopHost(
          auth: await _guest(),
          cart: CartProvider(),
          catalog: loadedTestCatalog(),
          initial: AppRoutes.shop,
        ),
      );
      await tester.pump();

      expect(find.text('Our Products'), findsOneWidget);
      expect(find.text('PICKED FROM THE REPORT'), findsNothing);
      for (final product in testCatalog) {
        expect(find.text(product.name), findsWidgets, reason: product.name);
      }
    });

    testWidgets('Add asks to sign in, and Not now leaves the cart empty', (
      tester,
    ) async {
      final cart = CartProvider();
      final auth = await _guest();
      await tester.pumpWidget(
        _shopHost(
          auth: auth,
          cart: cart,
          catalog: loadedTestCatalog(),
          initial: '${AppRoutes.productDetail}/gut-probiotic',
        ),
      );
      await tester.pump();

      await tester.tap(find.textContaining('Add to cart'));
      await tester.pumpAndSettle();

      expect(find.text(kSignInPromptCartTitle), findsOneWidget);
      expect(find.text('Log in'), findsOneWidget);
      expect(find.text('Sign up'), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);

      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();

      expect(find.text(kSignInPromptCartTitle), findsNothing);
      expect(cart.isEmpty, isTrue);
      expect(auth.pendingAction, isNull);
      // Still on the product.
      expect(find.text('Gut Probiotic Powder'), findsWidgets);
    });

    testWidgets('Log in remembers the product and opens sign-in on top', (
      tester,
    ) async {
      final cart = CartProvider();
      final auth = await _guest();
      await tester.pumpWidget(
        _shopHost(
          auth: auth,
          cart: cart,
          catalog: loadedTestCatalog(),
          initial: '${AppRoutes.productDetail}/gut-probiotic',
        ),
      );
      await tester.pump();

      await tester.tap(find.textContaining('Add to cart'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();

      expect(find.text('SIGN IN PAGE'), findsOneWidget);
      expect(cart.isEmpty, isTrue, reason: 'nothing added before sign-in');
      expect(auth.pendingAction?.addProductId, 'gut-probiotic');
      expect(
        auth.pendingAction?.destination,
        '${AppRoutes.productDetail}/gut-probiotic',
      );
    });

    testWidgets('the cart icon asks to sign in instead of opening the cart', (
      tester,
    ) async {
      await tester.pumpWidget(
        _shopHost(
          auth: await _guest(),
          cart: CartProvider(),
          catalog: loadedTestCatalog(),
          initial: AppRoutes.shop,
        ),
      );
      await tester.pump();

      await tester.tap(find.bySemanticsLabel('Cart'));
      await tester.pumpAndSettle();

      expect(find.text(kSignInPromptCartTitle), findsOneWidget);
      expect(find.text('CART PAGE'), findsNothing);
    });

    testWidgets('asking twice in a row stacks one prompt, not two', (
      tester,
    ) async {
      await tester.pumpWidget(
        _shopHost(
          auth: await _guest(),
          cart: CartProvider(),
          catalog: loadedTestCatalog(),
          initial: '${AppRoutes.productDetail}/gut-probiotic',
        ),
      );
      await tester.pump();

      // Two requests before a frame — a double tap, or a handler re-run by
      // a rebuild.
      final context = tester.element(find.byType(ProductDetailScreen));
      const action = PendingAuthAction.open(AppRoutes.cart);
      expect(requireAccount(context, action), isFalse);
      expect(requireAccount(context, action), isFalse);
      await tester.pumpAndSettle();

      expect(find.byType(SignInPromptSheet), findsOneWidget);
    });

    testWidgets('a signed-in user adds to the cart with no prompt', (
      tester,
    ) async {
      final cart = CartProvider();
      // Default provider: not a guest — the path every account has today.
      final auth = AuthProvider();
      await tester.pumpWidget(
        _shopHost(
          auth: auth,
          cart: cart,
          catalog: loadedTestCatalog(),
          initial: '${AppRoutes.productDetail}/gut-probiotic',
        ),
      );
      await tester.pump();

      await tester.tap(find.textContaining('Add to cart'));
      await tester.pumpAndSettle();

      expect(find.byType(SignInPromptSheet), findsNothing);
      expect(cart.quantityOf('gut-probiotic'), 1);
    });
  });

  group('what a guest keeps when they sign in', () {
    test('only Save report carries guest data into the account', () {
      expect(
        PendingAuthAction.keepsGuestData(
          const PendingAuthAction.saveReport(
            destination: AppRoutes.report,
            identity: 'p1@2026-01-01T00:00:00.000Z',
          ),
        ),
        isTrue,
      );
      for (final action in <PendingAuthAction?>[
        null,
        const PendingAuthAction.open(AppRoutes.cart),
        const PendingAuthAction.open(AppRoutes.account),
        const PendingAuthAction.open(AppRoutes.orders),
        const PendingAuthAction.addToCart(
          destination: '/shop',
          productId: 'calmx',
        ),
      ]) {
        expect(
          PendingAuthAction.keepsGuestData(action),
          isFalse,
          reason: '$action',
        );
      }
    });

    Future<QuizProvider> quizWithReport() async {
      final result = ScoreResult.calculate(
        rawScore: 80,
        minPossibleScore: 0,
        maxPossibleScore: 100,
        petId: 'p1',
      );
      SharedPreferences.setMockInitialValues({
        ..._guestPrefs(),
        'quiz_state': jsonEncode({
          'history': [result.toJson()],
          'drafts': {},
        }),
      });
      final quiz = QuizProvider();
      await quiz.init();
      quiz.bindPet('p1');
      return quiz;
    }

    testWidgets('a guest with a report is warned before a cart sign-in', (
      tester,
    ) async {
      final quiz = await quizWithReport();
      final auth = AuthProvider();
      await auth.init();
      await tester.pumpWidget(
        _shopHost(
          auth: auth,
          cart: CartProvider(),
          catalog: loadedTestCatalog(),
          initial: '${AppRoutes.productDetail}/gut-probiotic',
          quiz: quiz,
        ),
      );
      await tester.pump();

      await tester.tap(find.textContaining('Add to cart'));
      await tester.pumpAndSettle();

      expect(find.text(kSignInPromptCartTitle), findsOneWidget);
      expect(find.text(kGuestReportNotKeptNotice), findsOneWidget);
    });

    testWidgets('no warning when there is no report to lose', (tester) async {
      await tester.pumpWidget(
        _shopHost(
          auth: await _guest(),
          cart: CartProvider(),
          catalog: loadedTestCatalog(),
          initial: '${AppRoutes.productDetail}/gut-probiotic',
        ),
      );
      await tester.pump();

      await tester.tap(find.textContaining('Add to cart'));
      await tester.pumpAndSettle();

      expect(find.text(kGuestReportNotKeptNotice), findsNothing);
    });

    testWidgets('no warning on Save report itself', (tester) async {
      final quiz = await quizWithReport();
      final auth = AuthProvider();
      await auth.init();
      await tester.pumpWidget(
        _shopHost(
          auth: auth,
          cart: CartProvider(),
          catalog: loadedTestCatalog(),
          initial: '${AppRoutes.productDetail}/gut-probiotic',
          quiz: quiz,
        ),
      );
      await tester.pump();

      final context = tester.element(find.byType(ProductDetailScreen));
      showSignInPrompt(
        context,
        action: PendingAuthAction.saveReport(
          destination: AppRoutes.report,
          identity: QuizProvider.identityOf(quiz.result!),
        ),
        title: 'Sign in to save your report',
      );
      await tester.pumpAndSettle();

      expect(find.text('Sign in to save your report'), findsOneWidget);
      expect(find.text(kGuestReportNotKeptNotice), findsNothing);
    });
  });
  group('account screen as a guest', () {
    Widget host(AuthProvider auth) {
      final router = GoRouter(
        initialLocation: AppRoutes.account,
        routes: [
          GoRoute(
            path: AppRoutes.account,
            builder: (_, _) => const AccountScreen(),
          ),
          for (final (path, label) in [
            (AppRoutes.orders, 'ORDERS PAGE'),
            (AppRoutes.pets, 'PETS PAGE'),
            (AppRoutes.ownerProfile, 'OWNER PAGE'),
            (AppRoutes.addresses, 'ADDRESSES PAGE'),
            (AppRoutes.deleteAccount, 'DELETE PAGE'),
            (AppRoutes.reminders, 'REMINDERS PAGE'),
            (AppRoutes.language, 'LANGUAGE PAGE'),
            (AppRoutes.terms, 'TERMS PAGE'),
            (AppRoutes.privacy, 'PRIVACY PAGE'),
            (AppRoutes.signIn, 'SIGN IN PAGE'),
            (AppRoutes.signUp, 'SIGN UP PAGE'),
          ])
            GoRoute(
              path: path,
              builder: (_, _) => Scaffold(body: Text(label)),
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

    Future<void> tapRow(WidgetTester tester, String label) async {
      await tester.scrollUntilVisible(find.text(label), 80);
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    testWidgets('shows the device settings and a way in, not Log out', (
      tester,
    ) async {
      await tester.pumpWidget(host(await _guest()));
      await tester.pump();

      expect(find.text('Guest'), findsOneWidget);
      expect(find.text('Theme'), findsOneWidget);
      expect(find.text('Language'), findsOneWidget);
      expect(find.text('Reminders & notifications'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Log in or sign up'), 80);
      expect(find.text('Log out'), findsNothing);
    });

    for (final (row, page) in [
      ('Language', 'LANGUAGE PAGE'),
      ('Reminders & notifications', 'REMINDERS PAGE'),
      ('Terms of Service', 'TERMS PAGE'),
      ('Privacy Policy', 'PRIVACY PAGE'),
    ]) {
      testWidgets('"$row" opens without a sign-in prompt', (tester) async {
        await tester.pumpWidget(host(await _guest()));
        await tester.pump();
        await tapRow(tester, row);

        expect(find.byType(SignInPromptSheet), findsNothing);
        expect(find.text(page), findsOneWidget);
      });
    }

    testWidgets('changing the theme asks for nothing', (tester) async {
      await tester.pumpWidget(host(await _guest()));
      await tester.pump();
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(find.byType(SignInPromptSheet), findsNothing);
    });

    for (final (row, title) in [
      ('Owner profile', 'Sign in to view your profile'),
      ('My pets', 'Sign in to manage your pets'),
      ('Orders', 'Sign in to see your orders'),
      ('Delivery address', 'Sign in to manage your addresses'),
      ('Delete account', 'Sign in to manage your account'),
    ]) {
      testWidgets('"$row" asks a guest to sign in and stays put', (
        tester,
      ) async {
        final auth = await _guest();
        await tester.pumpWidget(host(auth));
        await tester.pump();
        await tapRow(tester, row);

        expect(find.text(title), findsOneWidget);
        await tester.tap(find.text('Not now'));
        await tester.pumpAndSettle();
        expect(find.byType(AccountScreen), findsOneWidget);
        expect(find.byType(SignInPromptSheet), findsNothing);
        expect(auth.pendingAction, isNull);
      });
    }

    testWidgets('Log in from a gated row returns to that row after sign-in', (
      tester,
    ) async {
      final auth = await _guest();
      await tester.pumpWidget(host(auth));
      await tester.pump();
      await tapRow(tester, 'Orders');
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();

      expect(find.text('SIGN IN PAGE'), findsOneWidget);
      expect(auth.pendingAction?.destination, AppRoutes.orders);
      // Not a Save report: signing in here does not carry guest data.
      expect(PendingAuthAction.keepsGuestData(auth.pendingAction), isFalse);
    });

    testWidgets('an account opens every row directly, Log out unchanged', (
      tester,
    ) async {
      // Not a guest: the path every account has today.
      final auth = AuthProvider();
      await auth.init();
      await tester.pumpWidget(host(auth));
      await tester.pump();

      expect(find.text('Guest'), findsNothing);
      await tapRow(tester, 'Orders');
      expect(find.byType(SignInPromptSheet), findsNothing);
      expect(find.text('ORDERS PAGE'), findsOneWidget);
    });

    testWidgets('an account still sees Log out', (tester) async {
      final auth = AuthProvider();
      await auth.init();
      await tester.pumpWidget(host(auth));
      await tester.pump();
      await tester.scrollUntilVisible(find.text('Log out'), 80);
      expect(find.text('Log in or sign up'), findsNothing);
    });
  });
}
