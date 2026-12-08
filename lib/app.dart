import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'config/routes.dart';
import 'config/theme.dart';
import 'models/pending_auth_action.dart';
import 'providers/auth_provider.dart';
import 'providers/cart_provider.dart';
import 'providers/product_provider.dart';
import 'providers/quiz_provider.dart';
import 'providers/reminders_provider.dart';
import 'services/reminder_scheduler.dart';
import 'providers/onboarding_provider.dart';
import 'providers/theme_provider.dart';
import 'providers/app_startup_provider.dart';
import 'providers/firebase_startup_provider.dart';
import 'providers/pet_info_provider.dart';
import 'screens/startup/firebase_unavailable_screen.dart';
import 'services/app_sharer.dart';
import 'services/crash_reporter.dart';
import 'services/pending_action_effects.dart';
import 'services/report_pdf.dart';

/// The app, gated on Firebase actually being available.
///
/// The gate sits here rather than in the router: [AppRoutes] redirects on
/// account state, and a failure that happens before any account can be read
/// is not a navigation decision. Wrapping keeps the routing architecture
/// untouched and means the router is never built over a Firebase that is not
/// there.
class MyPetFitApp extends StatelessWidget {
  const MyPetFitApp({super.key});

  @override
  Widget build(BuildContext context) {
    final firebase = context.watch<FirebaseStartupProvider>();

    if (firebase.hasFailed) {
      return MaterialApp(
        title: 'MyPetFit',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: context.watch<ThemeProvider>().mode,
        home: FirebaseUnavailableScreen(onRetry: firebase.connect),
      );
    }

    return const _RoutedApp();
  }
}

class _RoutedApp extends StatefulWidget {
  const _RoutedApp();

  @override
  State<_RoutedApp> createState() => _MyPetFitAppState();
}

class _MyPetFitAppState extends State<_RoutedApp> {
  late final GoRouter _router;
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  late final AuthProvider _auth;
  late final AppStartupProvider _startup;

  /// Whether the last state seen was a guest, so the moment a guest becomes
  /// an account can be told apart from an ordinary launch.
  bool _wasGuest = false;

  /// The pets that existed while browsing as a guest, captured at the
  /// instant of sign-in — before the account's own pets are restored on top
  /// of them. Their reports are the ones to carry into the account.
  Set<String>? _guestPetIds;

  /// The pending action already acted on, so a second notification for the
  /// same sign-in cannot add the same product twice.
  PendingAuthAction? _handled;

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthProvider>();
    _startup = context.read<AppStartupProvider>();
    // Built once with the live providers. The router listens to both itself
    // (refreshListenable) and re-evaluates redirects whenever either notifies.
    _router = AppRoutes.build(
      authProvider: _auth,
      onboardingProvider: context.read<OnboardingProvider>(),
      appStartupProvider: _startup,
      petInfoProvider: context.read<PetInfoProvider>(),
    );
    // Seeded from the current state, not only from later notifications.
    // When Firebase failed at launch and came up on a retry, this widget is
    // built after a restored guest session has already loaded and been
    // announced; starting from false, the guest's next sign-in looked like
    // an ordinary launch, nothing was discarded, and the account restore
    // uploaded the guest's pet and consent into that account.
    _wasGuest = _auth.isGuest;
    _auth.addListener(_onSessionChanged);
    _startup.addListener(_onSessionChanged);
  }

  @override
  void dispose() {
    _auth.removeListener(_onSessionChanged);
    _startup.removeListener(_onSessionChanged);
    super.dispose();
  }

  /// Finishes what a guest started once they have an account.
  ///
  /// Runs only after [AppStartupProvider] reports the account restored, so
  /// the cart and reports it touches belong to the account that just signed
  /// in. Nothing here signs anyone in or decides where they land first —
  /// the router does that, sending them to the pending destination.
  void _onSessionChanged() {
    if (_auth.isGuest) {
      _wasGuest = true;
      return;
    }

    if (_auth.isSignedIn && _wasGuest) {
      _wasGuest = false;
      // What a guest did on this device goes into the account only when
      // they asked for it, by choosing Save report. Any other sign-in —
      // from Add to cart, the cart, Account — starts the account clean.
      final pending = _auth.pendingAction;
      if (PendingAuthAction.keepsGuestData(pending)) {
        _guestPetIds = _keepOnlySavedReport(pending!.saveReportIdentity!);
      } else {
        _discardGuestData();
      }
    }

    if (!_auth.isSignedIn || !_startup.isReady) return;

    // The guest's pets reach the account through the startup reconcile like
    // any record created offline; their reports need asking for, because
    // results are only ever written to the cloud when they are scored.
    final guestPets = _guestPetIds;
    _guestPetIds = null;
    if (guestPets != null) {
      final quiz = context.read<QuizProvider>();
      for (final id in guestPets) {
        quiz.syncAssessmentsFor(id);
      }
    }

    final action = _auth.pendingAction;
    if (action == null || identical(action, _handled)) return;
    _handled = action;

    // After the frame, so the router has finished landing on the
    // destination before the action is cleared from under it.
    WidgetsBinding.instance.addPostFrameCallback((_) => _finish(action));
  }

  /// Narrows the guest's device data to the one report they chose to save
  /// and the pet it belongs to, and returns that pet's id for the upload.
  ///
  /// Save report is a request about *that* report. Other pets the guest
  /// added, and their other assessments, are dropped here — synchronously,
  /// before the account restore runs — so the restore uploads only what was
  /// asked for. If the report cannot be found, nothing at all is kept.
  Set<String> _keepOnlySavedReport(String identity) {
    final petId = context.read<QuizProvider>().retainOnlyReport(identity);
    context.read<PetInfoProvider>().retainOnlyPet(petId);
    return {?petId};
  }

  /// Clears the guest's on-device pet, consent, assessments and reminder.
  ///
  /// Must run at the instant of sign-in, before the account is restored:
  /// the startup reconcile uploads every device-only pet and consent it
  /// finds, which is exactly how guest data would otherwise reach an account
  /// that never asked for it. Both resets clear memory synchronously before
  /// their first await, so the restore that follows a frame later sees
  /// nothing of the guest's.
  ///
  /// The same set of resets sign-out performs, for the same reason: this is
  /// per-person state on a shared device.
  void _discardGuestData() {
    context.read<PetInfoProvider>().reset();
    context.read<QuizProvider>().resetAll();
    context.read<ReminderScheduler>().cancelAll();
    context.read<RemindersProvider>().reset();
  }

  void _finish(PendingAuthAction action) {
    if (!mounted) return;
    var note = completePendingAdd(
      action,
      context.read<CartProvider>(),
      context.read<ProductProvider>().products,
    );

    final saved = action.saveReportIdentity;
    if (saved != null) {
      note = context.read<QuizProvider>().reportByIdentity(saved) != null
          ? 'Your report has been added to your account'
          : "Couldn't find that report to save. Please take the assessment "
                'again.';
    }

    if (_router.routerDelegate.currentConfiguration.uri.path !=
        action.destination) {
      _router.go(action.destination);
    }

    // Cleared a frame later still, by which point the destination is the
    // current location and no redirect will read it again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(_auth.pendingAction, action)) _auth.clearPendingAction();
    });

    if (note != null) {
      _messenger.currentState?.showSnackBar(
        SnackBar(content: Text(note), behavior: SnackBarBehavior.floating),
      );
    }

    // Share MyPetFit, asked for as a guest: the sheet opens once the
    // destination has landed. [AppSharer] refuses a second sheet while one
    // is open, and [_handled] keeps this from running twice per sign-in.
    if (action.shareApp) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          await AppSharer.share(origin: _screenOrigin());
        } catch (error, stack) {
          CrashReporter.report(error, stack);
        }
      });
    }

    // The PDF a guest asked for, opened once the destination has landed.
    // The guest's report was cleared at sign-in (only Save report keeps
    // it); the action carries its own copy, used here and nowhere else.
    if (action.reportExport != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          await completePendingExport(action, _openExport);
        } catch (error, stack) {
          CrashReporter.report(error, stack);
          _messenger.currentState?.showSnackBar(
            const SnackBar(
              content: Text("Couldn't prepare the report. Please try again."),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      });
    }
  }

  Future<void> _openExport(PendingReportExport export) async {
    switch (export.kind) {
      case ReportExportKind.share:
        await ReportPdf.share(
          result: export.result,
          pet: export.pet,
          owner: export.owner,
          origin: _screenOrigin(),
        );
      case ReportExportKind.print:
        await ReportPdf.printDocument(
          result: export.result,
          pet: export.pet,
          owner: export.owner,
        );
    }
  }

  /// Where an iPad share sheet anchors when no button opened it: the middle
  /// of the screen. Phones ignore it.
  Rect? _screenOrigin() {
    final box = _router.routerDelegate.navigatorKey.currentContext
        ?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return Rect.fromCenter(
      center: box.size.center(Offset.zero),
      width: 1,
      height: 1,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Watched rather than read: selecting an appearance in settings has to
    // repaint the whole app, and ThemeMode.system needs MaterialApp to stay
    // subscribed to platform brightness changes.
    final themeMode = context.watch<ThemeProvider>().mode;

    return MaterialApp.router(
      title: 'MyPetFit',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      routerConfig: _router,
      scaffoldMessengerKey: _messenger,
      // Android's Display size and Font size settings both feed textScaler,
      // and Samsung's One UI ships several steps above 1.0. Every layout here
      // flexes, but past ~1.3 the dense screens (assessment options, product
      // grid) stop being readable rather than merely tall — so honour the
      // user's preference up to that point and hold there.
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: media.textScaler.clamp(
              minScaleFactor: 1,
              maxScaleFactor: 1.3,
            ),
          ),
          child: child!,
        );
      },
    );
  }
}
