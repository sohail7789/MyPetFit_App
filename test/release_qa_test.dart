import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mypetfit_app/config/app_version.dart';
import 'package:mypetfit_app/config/theme.dart';
import 'package:mypetfit_app/data/questions_data.dart';
import 'package:mypetfit_app/models/consent_state.dart';
import 'package:mypetfit_app/models/pet_info.dart';
import 'package:mypetfit_app/models/product.dart';
import 'package:mypetfit_app/providers/cart_provider.dart';
import 'package:mypetfit_app/providers/pet_info_provider.dart';
import 'package:mypetfit_app/providers/product_provider.dart';
import 'package:mypetfit_app/providers/quiz_provider.dart';
import 'package:mypetfit_app/screens/shop/product_detail_screen.dart';
import 'package:mypetfit_app/services/firestore_service.dart'
    show CatalogUnavailableException, checkCatalogSnapshot;
import 'package:mypetfit_app/services/photo_uploader.dart';
import 'package:mypetfit_app/widgets/back_fallback.dart';

import 'support/fake_cloud.dart';
import 'support/network_image_stub.dart';
import 'support/product_fixtures.dart';

/// Checks added in the 1.1.0+7 release pass: the version the app reports,
/// the catalogue's recovery from a failed load, and photos carried by the
/// startup reconcile.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(StubNetworkImages.install);

  group('version', () {
    test('pubspec declares the release: 1.1.0, build 7', () {
      final line = RegExp(
        r'^version:\s*(\S+)',
        multiLine: true,
      ).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
      expect(line, '1.1.0+7');
    });

    test(
      'the build name the tool passes wins over the bundled pubspec',
      () async {
        AppVersion.resetForTest();
        final version = await AppVersion.load(
          bundle: _TextBundle('version: 9.9.9+1\n'),
          define: '1.1.0',
        );
        expect(version, '1.1.0');
      },
    );

    test('without a build name, the bundled pubspec is read', () async {
      AppVersion.resetForTest();
      final version = await AppVersion.load(
        bundle: _TextBundle('name: x\nversion: 1.1.0+7\n'),
        define: '',
      );
      expect(version, '1.1.0');
    });

    test('a malformed build name is not shown', () async {
      AppVersion.resetForTest();
      final version = await AppVersion.load(
        bundle: _TextBundle('name: x\n'),
        define: 'not-a-version',
      );
      expect(version, isNull);
      expect(AppVersion.normalise(' 1.1.0 '), '1.1.0');
      expect(AppVersion.normalise('1.1'), isNull);
    });

    test('no hardcoded version label is left in the app', () {
      final offenders = <String>[];
      for (final file in Directory('lib').listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        final text = file.readAsStringSync();
        if (RegExp(r"'[^']*MyPetFit v[0-9]").hasMatch(text)) {
          offenders.add(file.path);
        }
      }
      expect(offenders, isEmpty);
    });

    tearDown(AppVersion.resetForTest);
  });

  group('catalogue load', () {
    test('an empty catalogue from the offline cache is a failure', () {
      expect(
        () => checkCatalogSnapshot(isEmpty: true, fromCache: true),
        throwsA(isA<CatalogUnavailableException>()),
      );
      // The server's own empty answer is the genuine empty state.
      checkCatalogSnapshot(isEmpty: true, fromCache: false);
      // A cached catalogue with products in it is fine offline.
      checkCatalogSnapshot(isEmpty: false, fromCache: true);
    });

    test('a successful retry clears the earlier failure', () async {
      final service = _FlakyCatalog();
      final catalog = ProductProvider(service: service);

      await catalog.loadProducts();
      expect(catalog.error, isNotNull);

      service.failing = false;
      await catalog.loadProducts();
      expect(catalog.error, isNull);
      expect(catalog.products, isNotEmpty);
    });

    test('a retry while a load is running does not start a second', () async {
      final service = _FlakyCatalog()..failing = false;
      final gate = Completer<void>();
      service.gate = gate.future;
      final catalog = ProductProvider(service: service);

      final first = catalog.loadProducts();
      await catalog.loadProducts();
      expect(service.reads, 1);
      gate.complete();
      await first;
      expect(catalog.loading, isFalse);
    });

    testWidgets('product detail offers a retry when the catalogue failed', (
      tester,
    ) async {
      final service = _FlakyCatalog();
      final catalog = ProductProvider(service: service);
      await catalog.loadProducts();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: catalog),
            ChangeNotifierProvider(create: (_) => CartProvider()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: ProductDetailScreen(productId: testCatalog.first.id),
          ),
        ),
      );

      expect(find.text("Couldn't load this product"), findsOneWidget);
      expect(find.text('Product not found'), findsNothing);

      service.failing = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(service.reads, 2);
      expect(find.text("Couldn't load this product"), findsNothing);
    });
  });

  group('system Back in the assessment flow', () {
    GoRouter router(String initial, {bool Function()? onBack}) => GoRouter(
      initialLocation: initial,
      routes: [
        GoRoute(path: '/home', builder: (_, _) => const Text('HOME')),
        GoRoute(
          path: '/form',
          builder: (_, _) => BackFallback(
            fallback: '/home',
            onBack: onBack,
            child: const Text('FORM'),
          ),
        ),
      ],
    );

    testWidgets('with nothing underneath, Back lands on the fallback', (
      tester,
    ) async {
      final r = router('/form');
      await tester.pumpWidget(MaterialApp.router(routerConfig: r));
      expect(find.text('FORM'), findsOneWidget);

      // What the Android back button sends.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('HOME'), findsOneWidget);
      expect(r.routerDelegate.currentConfiguration.uri.path, '/home');
    });

    testWidgets('with a page underneath, Back simply pops', (tester) async {
      final r = router('/home');
      await tester.pumpWidget(MaterialApp.router(routerConfig: r));
      r.push('/form');
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('HOME'), findsOneWidget);
    });

    testWidgets('a screen can handle Back itself first', (tester) async {
      var handled = 0;
      final r = router(
        '/form',
        onBack: () {
          handled++;
          return true;
        },
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: r));

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(handled, 1);
      expect(find.text('FORM'), findsOneWidget);
    });
  });

  group('resume card after a finished assessment', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    /// Answers every scored question and leaves the optional ones blank,
    /// which the questionnaire allows.
    QuizProvider answeredWithoutOptional() {
      final quiz = QuizProvider(service: FakeCloud())..bindPet('p1');
      for (final category in healthCategories) {
        for (final q in category.scoredQuestions) {
          quiz.selectAnswer(q.id, q.answers.last);
        }
      }
      return quiz;
    }

    test('is not offered once the answers have been scored', () async {
      final quiz = answeredWithoutOptional();
      expect(quiz.answeredCount, lessThan(quiz.totalQuestions));
      expect(quiz.hasResumableProgress, isTrue);

      await quiz.calculateResult();

      expect(quiz.hasResumableProgress, isFalse);
      // The answers themselves are kept, for Back from the report.
      expect(quiz.answeredCount, greaterThan(0));
    });

    test('changing an answer afterwards makes it a draft again', () async {
      final quiz = answeredWithoutOptional();
      await quiz.calculateResult();

      final q = allQuestions.first;
      quiz.selectAnswer(q.id, q.answers.first);

      expect(quiz.hasResumableProgress, isTrue);
    });

    test('survives a restart', () async {
      final quiz = answeredWithoutOptional();
      await quiz.calculateResult();
      await pumpEventQueue();

      final again = QuizProvider(service: FakeCloud());
      await again.init();
      again.bindPet('p1');
      expect(again.answeredCount, quiz.answeredCount);
      expect(again.hasResumableProgress, isFalse);
    });
  });

  test(
    'a finished draft saved by an older build is not offered either',
    () async {
      final scored = {
        for (final c in healthCategories)
          for (final q in c.scoredQuestions) q.id: q.answers.last.id,
      };
      final result = {
        'rawScore': 80,
        'maxPossibleScore': 100,
        'percentageScore': 80,
        'category': 'good',
        'categoryScores': <String, double>{},
        'completedAt': '2026-11-01T10:00:00.000Z',
        'petId': 'p1',
      };
      SharedPreferences.setMockInitialValues({
        'quiz_state': jsonEncode({
          'history': [result],
          'drafts': {
            // Older builds wrote no 'scored' key.
            'p1': {'categoryIndex': 8, 'answers': scored},
            // A genuinely part-done draft for a pet with no report yet.
            'p2': {
              'categoryIndex': 0,
              'answers': {
                allQuestions.first.id: allQuestions.first.answers.first.id,
              },
            },
          },
        }),
      });
      final quiz = QuizProvider(service: FakeCloud());
      await quiz.init();

      quiz.bindPet('p1');
      expect(quiz.answeredCount, greaterThan(0));
      expect(quiz.hasResumableProgress, isFalse);

      quiz.bindPet('p2');
      expect(quiz.hasResumableProgress, isTrue);
    },
  );

  group('startup reconcile and photos', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('reconcile_photo');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test(
      'a device-only pet is uploaded with its photo, never its path',
      () async {
        final photo = File('${dir.path}/pet.jpg')..writeAsBytesSync([1, 2, 3]);
        final local = PetInfo(
          id: 'p1',
          name: 'Bruno',
          breed: 'Indie',
          ageYears: 2,
          ageMonths: 0,
          gender: PetGender.male,
          weightKg: 10,
          heightCm: 40,
          photoPath: photo.path,
          updatedAt: DateTime.utc(2026, 11, 1),
        );
        SharedPreferences.setMockInitialValues({
          'pet_info_state': jsonEncode({
            'pets': [local.toJson()],
            'activePetIndex': 0,
            'consentGiven': true,
          }),
        });
        final cloud = FakeCloud(
          consent: ConsentState(given: true, updatedAt: DateTime.utc(2026)),
        );
        final uploader = _Uploader();
        final pets = PetInfoProvider(service: cloud, uploader: uploader);
        await pets.init();

        await pets.loadPetsFromFirestore();
        await pumpEventQueue();

        expect(uploader.uploaded, ['users/u1/pets/p1/profile.jpg']);
        final stored = cloud.pets.single;
        expect(stored.photoPath, startsWith('https://'));
        expect(stored.photoPath, isNot(contains(dir.path)));
        // The device copy adopts the durable URL too.
        expect(pets.pets.single.photoPath, stored.photoPath);
      },
    );
  });
}

/// An [AssetBundle] that serves [text] for every key.
class _TextBundle extends CachingAssetBundle {
  _TextBundle(this.text);
  final String text;

  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(Uint8List.fromList(utf8.encode(text)));
}

/// A catalogue that fails until told otherwise, and counts its reads.
class _FlakyCatalog extends FakeCatalogService {
  _FlakyCatalog() : super(testCatalog);

  bool failing = true;
  int reads = 0;
  Future<void>? gate;

  @override
  Future<List<Product>> getProducts() async {
    reads++;
    if (gate != null) await gate;
    if (failing) throw const SocketException('offline');
    return super.getProducts();
  }
}

/// Records uploads and answers with a Storage-style URL.
class _Uploader implements PhotoUploader {
  final List<String> uploaded = [];

  Future<String> _upload(String path) async {
    uploaded.add(path);
    return 'https://firebasestorage.googleapis.com/v0/b/test/o/'
        '${Uri.encodeComponent(path)}?alt=media';
  }

  @override
  Future<String> uploadOwnerPhoto(File file) =>
      _upload('users/u1/profile/profile.jpg');

  @override
  Future<String> uploadPetPhoto(String petId, File file) =>
      _upload('users/u1/pets/$petId/profile.jpg');

  @override
  Future<void> deleteOwnerPhoto() async {}

  @override
  Future<void> deletePetPhoto(String petId) async {}

  @override
  Future<void> deleteAt(String url) async {}
}
