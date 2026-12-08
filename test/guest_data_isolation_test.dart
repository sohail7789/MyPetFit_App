import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mypetfit_app/app.dart';
import 'package:mypetfit_app/config/routes.dart';
import 'package:mypetfit_app/models/consent_state.dart';
import 'package:mypetfit_app/models/owner_profile.dart';
import 'package:mypetfit_app/models/pending_auth_action.dart';
import 'package:mypetfit_app/models/pet_info.dart';
import 'package:mypetfit_app/models/score_result.dart';
import 'package:mypetfit_app/providers/address_provider.dart';
import 'package:mypetfit_app/providers/app_startup_provider.dart';
import 'package:mypetfit_app/providers/auth_provider.dart';
import 'package:mypetfit_app/providers/cart_provider.dart';
import 'package:mypetfit_app/providers/dashboard_provider.dart';
import 'package:mypetfit_app/providers/firebase_startup_provider.dart';
import 'package:mypetfit_app/providers/locale_provider.dart';
import 'package:mypetfit_app/providers/onboarding_provider.dart';
import 'package:mypetfit_app/providers/pet_info_provider.dart';
import 'package:mypetfit_app/providers/product_provider.dart';
import 'package:mypetfit_app/providers/quiz_provider.dart';
import 'package:mypetfit_app/providers/reminders_provider.dart';
import 'package:mypetfit_app/providers/theme_provider.dart';
import 'package:mypetfit_app/services/reminder_gateway.dart';
import 'package:mypetfit_app/services/reminder_scheduler.dart';

import 'support/fake_cloud.dart';
import 'support/network_image_stub.dart';

/// Guest data must reach an account only when the guest asked for it, and
/// then only what they asked for.
///
/// Drives the real app shell — its sign-in listener, the router's startup
/// funnel and the account restore — against an in-memory account, so what
/// is asserted is what the cloud ends up holding.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(StubNetworkImages.install);

  PetInfo pet(String id, String name) => PetInfo(
    id: id,
    name: name,
    breed: 'Indie',
    ageYears: 3,
    ageMonths: 0,
    gender: PetGender.female,
    weightKg: 12,
    heightCm: 40,
    updatedAt: DateTime.utc(2026, 11, 1),
  );

  ScoreResult report(String petId, int day) => ScoreResult(
    rawScore: 60,
    maxPossibleScore: 100,
    percentageScore: 60,
    category: HealthCategory.good,
    categoryScores: const {'Skin & Coat Health': 60},
    completedAt: DateTime.utc(2026, 11, day, 10),
    petId: petId,
  );

  // What the guest built up on this device: two pets, three reports.
  final guestNewest = report('g1', 20);
  final guestOlder = report('g1', 10);
  final guestOtherPet = report('g2', 15);

  Map<String, Object> guestDevice() => {
    'onboarding_complete': true,
    'auth_state': jsonEncode({'isSignedIn': false, 'isGuest': true}),
    'pet_info_state': jsonEncode({
      'pets': [
        pet('g1', 'Guest Dog').toJson(),
        pet('g2', 'Guest Cat').toJson(),
      ],
      'activePetIndex': 0,
      'consentGiven': true,
      'consentUpdatedAt': '2026-11-01T00:00:00.000Z',
    }),
    'quiz_state': jsonEncode({
      'history': [
        guestNewest.toJson(),
        guestOtherPet.toJson(),
        guestOlder.toJson(),
      ],
      'drafts': {},
    }),
  };

  // The account the guest signs in to, with its own pet and report.
  FakeCloud account() => _NetworkCloud(
    consent: ConsentState(given: true, updatedAt: DateTime.utc(2026, 1, 1)),
    owner: OwnerProfile(
      ownerName: 'Account Owner',
      ownerPhone: '+91 90000 00000',
      ownerEmail: 'owner@example.com',
      updatedAt: DateTime.utc(2026, 1, 1),
    ),
    pets: [pet('a1', 'Account Dog')],
    assessments: {
      'a1': [report('a1', 5)],
    },
  );

  late FakeCloud cloud;
  late AuthProvider auth;
  late PetInfoProvider pets;
  late QuizProvider quiz;

  Widget app() => MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: auth),
      ChangeNotifierProvider.value(value: pets),
      ChangeNotifierProvider.value(value: quiz),
      ChangeNotifierProvider(create: (_) => CartProvider()),
      ChangeNotifierProvider(create: (_) => DashboardProvider()),
      ChangeNotifierProvider(create: (_) => OnboardingProvider()..init()),
      ChangeNotifierProvider(create: (_) => ThemeProvider()),
      ChangeNotifierProvider(create: (_) => LocaleProvider()),
      ChangeNotifierProvider(create: (_) => AddressProvider()),
      ChangeNotifierProvider(create: (_) => AppStartupProvider()),
      ChangeNotifierProvider(create: (_) => RemindersProvider()),
      ChangeNotifierProvider(create: (_) => ProductProvider(service: cloud)),
      Provider(create: (_) => ReminderScheduler(const NoopReminderGateway())),
      ChangeNotifierProvider(
        create: (_) => FirebaseStartupProvider(initialise: () async {}),
      ),
    ],
    child: const MyPetFitApp(),
  );

  /// What a successful sign-in does to the session, minus Firebase: the
  /// persisted state now says "signed in", and the provider announces it.
  Future<void> signIn(WidgetTester tester) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'auth_state',
      jsonEncode({
        'isSignedIn': true,
        'isGuest': false,
        'email': 'owner@example.com',
      }),
    );
    await auth.init();
    // Startup restore, the queued uploads and the pending-action frames.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> boot(WidgetTester tester, {required bool lateRouter}) async {
    SharedPreferences.setMockInitialValues(guestDevice());
    cloud = account();
    auth = AuthProvider();
    pets = PetInfoProvider(service: cloud);
    quiz = QuizProvider(service: cloud);
    await pets.init();
    await quiz.init();
    quiz.bindPet('g1');
    // lateRouter: the guest session is already restored and announced
    // before the routed app exists, which is what happens when Firebase
    // failed at launch and came up on a retry.
    if (lateRouter) await auth.init();
    await tester.pumpWidget(app());
    if (!lateRouter) await auth.init();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(auth.isGuest, isTrue);
  }

  Set<String> cloudPetIds() => {for (final p in cloud.pets) p.id};

  Set<String> cloudReportIds() => {
    for (final reports in cloud.assessments.values)
      for (final r in reports) QuizProvider.identityOf(r),
  };

  for (final lateRouter in [false, true]) {
    final when = lateRouter ? ' (app built after the guest restored)' : '';

    testWidgets('signing in for anything else uploads no guest data$when', (
      tester,
    ) async {
      await boot(tester, lateRouter: lateRouter);
      auth.requestSignIn(const PendingAuthAction.open(AppRoutes.account));

      await signIn(tester);

      expect(auth.isSignedIn, isTrue);
      expect(cloudPetIds(), {'a1'});
      expect(cloudReportIds(), {QuizProvider.identityOf(report('a1', 5))});
      // And the device now holds the account's data, not the guest's.
      expect({for (final p in pets.pets) p.id}, {'a1'});
      expect(quiz.historyFor('g1'), isEmpty);
      expect(quiz.historyFor('g2'), isEmpty);
    });

    testWidgets('signing in with nothing pending uploads no guest data$when', (
      tester,
    ) async {
      await boot(tester, lateRouter: lateRouter);

      await signIn(tester);

      expect(cloudPetIds(), {'a1'});
      expect(cloud.assessments.keys, ['a1']);
    });
  }

  testWidgets('Save report carries that report and its pet, nothing else', (
    tester,
  ) async {
    await boot(tester, lateRouter: false);
    auth.requestSignIn(
      PendingAuthAction.saveReport(
        destination: AppRoutes.report,
        identity: QuizProvider.identityOf(guestNewest),
      ),
    );

    await signIn(tester);

    // The saved report's pet joins the account's own; the guest's other
    // pet does not.
    expect(cloudPetIds(), {'a1', 'g1'});
    // Only the report that was saved — not the same pet's older one, and
    // nothing for the other pet.
    expect(cloudReportIds(), {
      QuizProvider.identityOf(report('a1', 5)),
      QuizProvider.identityOf(guestNewest),
    });
    expect(cloud.assessments['g1'], hasLength(1));
    expect(cloud.assessments.containsKey('g2'), isFalse);

    // On the device: the account's records plus the one saved.
    expect({for (final p in pets.pets) p.id}, {'a1', 'g1'});
    expect(
      quiz.reportByIdentity(QuizProvider.identityOf(guestNewest)),
      isNotNull,
    );
    expect(quiz.reportByIdentity(QuizProvider.identityOf(guestOlder)), isNull);
    expect(quiz.historyFor('g2'), isEmpty);
    expect(auth.pendingAction, isNull);
  });

  group('retainOnlyReport / retainOnlyPet', () {
    setUp(() => SharedPreferences.setMockInitialValues(guestDevice()));

    test('keep exactly the named report and its pet', () async {
      final quiz = QuizProvider(service: FakeCloud());
      final pets = PetInfoProvider(service: FakeCloud());
      await quiz.init();
      await pets.init();

      final petId = quiz.retainOnlyReport(QuizProvider.identityOf(guestNewest));
      pets.retainOnlyPet(petId);

      expect(petId, 'g1');
      expect(quiz.historyFor('g1').map(QuizProvider.identityOf), [
        QuizProvider.identityOf(guestNewest),
      ]);
      expect(quiz.historyFor('g2'), isEmpty);
      expect(pets.pets.map((p) => p.id), ['g1']);
      expect(pets.consentGiven, isTrue);
      expect(pets.ownerInfo, isNull);
    });

    test('an unknown report keeps nothing at all', () async {
      final quiz = QuizProvider(service: FakeCloud());
      final pets = PetInfoProvider(service: FakeCloud());
      await quiz.init();
      await pets.init();

      final petId = quiz.retainOnlyReport('nobody@2000-01-01T00:00:00.000Z');
      pets.retainOnlyPet(petId);

      expect(petId, isNull);
      expect(quiz.historyFor('g1'), isEmpty);
      expect(pets.pets, isEmpty);
      expect(pets.consentGiven, isFalse);
    });

    test('the narrowing is on disk, so a restart cannot revive it', () async {
      final quiz = QuizProvider(service: FakeCloud());
      final pets = PetInfoProvider(service: FakeCloud());
      await quiz.init();
      await pets.init();

      pets.retainOnlyPet(
        quiz.retainOnlyReport(QuizProvider.identityOf(guestNewest)),
      );
      await Future<void>.delayed(Duration.zero);

      final quizAgain = QuizProvider(service: FakeCloud());
      final petsAgain = PetInfoProvider(service: FakeCloud());
      await quizAgain.init();
      await petsAgain.init();
      expect(petsAgain.pets.map((p) => p.id), ['g1']);
      expect(quizAgain.historyFor('g1'), hasLength(1));
      expect(quizAgain.historyFor('g2'), isEmpty);
    });
  });
}

/// [FakeCloud] with a network round trip on the first restore read, so the
/// account restore finishes after the route transition into the startup
/// screen, as it does on a device, rather than inside it.
class _NetworkCloud extends FakeCloud {
  _NetworkCloud({super.consent, super.owner, super.pets, super.assessments});

  @override
  Future<ConsentState?> getConsent() async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    return super.getConsent();
  }
}
