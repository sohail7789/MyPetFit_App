import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mypetfit_app/config/theme.dart';
import 'package:mypetfit_app/data/category_order.dart';
import 'package:mypetfit_app/data/questions_data.dart';
import 'package:mypetfit_app/models/question.dart';
import 'package:mypetfit_app/models/score_result.dart';
import 'package:mypetfit_app/providers/app_startup_provider.dart';
import 'package:mypetfit_app/providers/pet_info_provider.dart';
import 'package:mypetfit_app/providers/quiz_provider.dart';
import 'package:mypetfit_app/screens/quiz/widgets/question_card.dart';
import 'package:mypetfit_app/screens/report/report_card_screen.dart';
import 'package:mypetfit_app/services/report_pdf.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The approved client questionnaire, pinned field by field.
///
/// Every category, question and option id, in order, with each option's
/// score. Any change to `lib/data/questions_data.dart` that is not a
/// deliberate questionnaire update fails here first.
const _approved = <(String, String, Map<String, Map<String, int>>)>[
  (
    'skin_coat',
    'Skin & Coat Health',
    {
      'c1q1': {'c1q1a': 2, 'c1q1b': 4, 'c1q1c': 4, 'c1q1d': 8},
      'c1q2': {'c1q2a': 2, 'c1q2b': 4, 'c1q2c': 8},
    },
  ),
  (
    'activity_fitness',
    'Activity & Fitness Level',
    {
      'c2q1': {'c2q1a': 2, 'c2q1b': 4, 'c2q1c': 7, 'c2q1d': 8},
      'c2q2': {'c2q2a': 2, 'c2q2b': 4, 'c2q2c': 6, 'c2q2d': 8},
      'c2q3': {'c2q3a': 0, 'c2q3b': 4, 'c2q3c': 8, 'c2q3d': 10},
      'c2q4': {'c2q4a': 2, 'c2q4b': 4, 'c2q4c': 8},
      'c2q5': {'c2q5a': 8, 'c2q5b': 4},
      'c2q6': {'c2q6a': 4, 'c2q6b': 6, 'c2q6c': 8},
    },
  ),
  (
    'oral_vision_hearing',
    'Oral, Vision & Hearing',
    {
      'c3q1': {'c3q1a': 2, 'c3q1b': 5, 'c3q1c': 7, 'c3q1d': 10},
      'c3q2': {'c3q2a': 2, 'c3q2b': 4, 'c3q2c': 10},
      'c3q3': {'c3q3a': 0, 'c3q3b': 6, 'c3q3c': 10},
    },
  ),
  (
    'behavior_mental',
    'Behavior & Mental Wellness',
    {
      'c4q1': {'c4q1a': 0, 'c4q1b': 6, 'c4q1c': 6, 'c4q1d': 10},
      'c4q2': {'c4q2a': 0, 'c4q2b': 8, 'c4q2c': 10},
      'c4q3': {'c4q3a': 0, 'c4q3b': 2, 'c4q3c': 6, 'c4q3d': 10},
      'c4q4': {'c4q4a': 0, 'c4q4b': 4, 'c4q4c': 8, 'c4q4d': 10},
      'c4q5': {'c4q5a': 8, 'c4q5b': 2},
      'c4q6': {'c4q6a': 0, 'c4q6b': 4, 'c4q6c': 8},
    },
  ),
  (
    'sleep_nutrition',
    'Sleep & Nutrition',
    {
      'c5q1': {'c5q1a': 4, 'c5q1b': 6, 'c5q1c': 2},
      'c5q2': {'c5q2a': 2, 'c5q2b': 4},
      'c5q3': {'c5q3a': 2, 'c5q3b': 8, 'c5q3c': 10, 'c5q3d': 6},
      'c5q4': {'c5q4a': 2, 'c5q4b': 8, 'c5q4c': 4, 'c5q4d': 6},
      'c5q5': {'c5q5a': 2, 'c5q5b': 4, 'c5q5c': 8},
    },
  ),
  (
    'digestive_urinary',
    'Digestive & Urinary Health',
    {
      'c6q1': {'c6q1a': 4, 'c6q1b': 8, 'c6q1c': 10},
      'c6q2': {'c6q2e': 10, 'c6q2f': 4, 'c6q2g': 0},
      'c6q3': {'c6q3a': 2, 'c6q3b': 4, 'c6q3c': 6, 'c6q3d': 8},
      'c6q4': {'c6q4a': 0, 'c6q4b': 1, 'c6q4c': 4, 'c6q4d': 5, 'c6q4e': 8},
      'c6q5': {'c6q5a': 0, 'c6q5b': 6},
      'c6q6': {'c6q6a': 0, 'c6q6b': 4, 'c6q6c': 4, 'c6q6d': 8},
    },
  ),
  (
    'physical_internal',
    'Physical & Internal Health',
    {
      'c7q1': {'c7q1a': 0, 'c7q1b': 2, 'c7q1c': 6, 'c7q1d': 8},
      'c7q2': {'c7q2a': 2, 'c7q2b': 5, 'c7q2c': 8, 'c7q2d': 7},
      'c7q3': {'c7q3a': 2, 'c7q3b': 4, 'c7q3c': 8},
      'c7q4': {'c7q4a': 0, 'c7q4b': 6, 'c7q4c': 8},
      'c7q5': {'c7q5a': 0, 'c7q5b': 4, 'c7q5c': 8},
      'c7q6': {'c7q6a': 0, 'c7q6b': 8, 'c7q6c': 10},
    },
  ),
  (
    'medical_lifestyle',
    'Medical & Lifestyle Tracking',
    {
      'c8q1': {'c8q1a': 10, 'c8q1c': 4, 'c8q1b': 0},
      'c8q2': {'c8q2a': 10, 'c8q2c': 6, 'c8q2d': 4, 'c8q2b': 0},
      'c8q3': {'c8q3a': 2, 'c8q3b': 6},
      'c8q4': {'c8q4a': 4, 'c8q4b': 6, 'c8q4c': 6},
      'c8q5': {'c8q5a': 4, 'c8q5b': 6, 'c8q5c': 6},
      'c8q6': {'c8q6a': 4, 'c8q6b': 8},
    },
  ),
  (
    'additional_info',
    'Additional Information',
    {
      'c9q1': {'c9q1a': 0, 'c9q1b': 0},
      'c9q2': {'c9q2a': 0, 'c9q2b': 0, 'c9q2c': 0},
      'c9q3': {
        'c9q3a': 0,
        'c9q3b': 0,
        'c9q3c': 0,
        'c9q3d': 0,
        'c9q3e': 0,
        'c9q3f': 0,
      },
      'c9q4': {'c9q4a': 0, 'c9q4b': 0},
      'c9q5': {'c9q5a': 0, 'c9q5b': 0, 'c9q5c': 0},
    },
  ),
];

Question _q(String id) => allQuestions.firstWhere((q) => q.id == id);

Answer _a(String questionId, String answerId) =>
    _q(questionId).answers.firstWhere((a) => a.id == answerId);

Answer _best(Question q) =>
    q.answers.reduce((a, b) => b.score > a.score ? b : a);

Answer _worst(Question q) =>
    q.answers.reduce((a, b) => b.score < a.score ? b : a);

/// Answers every scored question with [pick].
QuizProvider _answerAll(Answer Function(Question) pick, {QuizProvider? into}) {
  final quiz = into ?? QuizProvider();
  for (final category in healthCategories) {
    for (final question in category.scoredQuestions) {
      quiz.selectAnswer(question.id, pick(question));
    }
  }
  return quiz;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('approved questionnaire structure', () {
    test('9 categories, 45 questions, 40 scored and 5 informational', () {
      expect(healthCategories, hasLength(9));
      expect(allQuestions, hasLength(45));
      expect(allQuestions.where((q) => q.countsTowardScore), hasLength(40));
      expect(allQuestions.where((q) => !q.isScored), hasLength(5));
    });

    test('category ids and names, in order', () {
      expect(
        [for (final c in healthCategories) (c.id, c.name)],
        [for (final c in _approved) (c.$1, c.$2)],
      );
    });

    test('question ids, in order, per category', () {
      for (var i = 0; i < _approved.length; i++) {
        expect(
          healthCategories[i].questions.map((q) => q.id).toList(),
          _approved[i].$3.keys.toList(),
          reason: _approved[i].$1,
        );
      }
    });

    test('every answer id, its order and its score', () {
      for (final (_, _, questions) in _approved) {
        for (final entry in questions.entries) {
          final question = _q(entry.key);
          expect(
            {for (final a in question.answers) a.id: a.score},
            entry.value,
            reason: entry.key,
          );
          expect(
            question.answers.map((a) => a.id).toList(),
            entry.value.keys.toList(),
            reason: '${entry.key} option order',
          );
        }
      }
    });

    test('ids are unique and every answer id extends its question id', () {
      final questionIds = allQuestions.map((q) => q.id).toList();
      expect(questionIds.toSet(), hasLength(questionIds.length));
      final answerIds = [
        for (final q in allQuestions) ...q.answers.map((a) => a.id),
      ];
      expect(answerIds.toSet(), hasLength(answerIds.length));
      for (final q in allQuestions) {
        for (final a in q.answers) {
          expect(a.id, startsWith(q.id));
        }
      }
    });

    test('the wording the client changed', () {
      expect(_a('c5q3', 'c5q3c').text, '2 meals');
      expect(_a('c5q3', 'c5q3d').text, '1 meal');
      expect(_a('c5q4', 'c5q4c').text, 'Home made food');
      expect(
        _a('c5q4', 'c5q4d').text,
        'Prescribed pet food and home made food',
      );
      expect(_q('c6q2').answers.map((a) => a.text), [
        'Yes, regularly',
        'Occasionally',
        'No, never',
      ]);
      expect(_q('c8q1').answers.map((a) => a.text), [
        'Regularly vaccinated (DHPPi+L4, ARV, Corona, K.Cough)',
        'Irregularly vaccinated',
        'Unvaccinated',
      ]);
      expect(_q('c8q2').answers.map((a) => a.text), [
        'Yes, both regularly',
        'Only regular deworming',
        'Only regular flea or tick control',
        'No',
      ]);
      expect(
        _a('c8q4', 'c8q4a').text,
        'Major surgery (head, gastric, internal organs, limb fractures)',
      );
      expect(
        _a('c8q4', 'c8q4b').text,
        'Minor surgery (lacerated wound suturing)',
      );
    });

    test('follow-up labels and hints', () {
      expect(
        {
          for (final q in allQuestions)
            if (q.hasFollowUp) q.id: (q.followLabel, q.followHint),
        },
        {
          'c5q5': (
            'Which supplements',
            'Minerals (Ca, Mg, Zn, Fe) / Vitamins (A, B, C, D)',
          ),
          'c6q2': (
            'Which gut-support products',
            'Prebiotics, postbiotics, digestive enzymes, fibres',
          ),
          'c8q1': ('Date of last vaccination', 'DD / MM / YYYY'),
          'c8q2': (
            'Date of last deworming / flea-tick treatment and brand',
            'DD / MM / YYYY — product brand',
          ),
          'c8q6': ('Device name', 'e.g. Fi, Whistle'),
          'c9q4': ('Medications', 'Name and dose'),
          'c9q5': ('Date and reason', 'DD / MM / YYYY — reason'),
        },
      );
    });

    test('only c9q3 is multi-select, and it is not scored', () {
      final multi = allQuestions.where((q) => q.isMulti).toList();
      expect(multi.map((q) => q.id), ['c9q3']);
      expect(multi.single.isScored, isFalse);
      expect(multi.single.countsTowardScore, isFalse);
    });
  });

  group('approved scoring', () {
    test('minimum 58 and maximum 334, derived from the data', () {
      expect(assessmentMinScore, 58);
      expect(assessmentMaxScore, 334);
      expect(
        [for (final c in healthCategories) (c.minScore, c.maxScore)],
        [
          (4, 16),
          (14, 50),
          (4, 30),
          (2, 56),
          (10, 36),
          (6, 50),
          (4, 50),
          (14, 46),
          (0, 0),
        ],
      );
    });

    test('the worst option everywhere scores the minimum and 0%', () async {
      final quiz = _answerAll(_worst);
      expect(quiz.fitnessPercent, 0);
      final result = await quiz.calculateResult();
      expect(result.rawScore, 58);
      expect(result.percentageScore, 0);
      expect(result.category, HealthCategory.critical);
    });

    test('the best option everywhere scores the maximum and 100%', () async {
      final quiz = _answerAll(_best);
      final result = await quiz.calculateResult();
      expect(result.rawScore, 334);
      expect(result.maxPossibleScore, 334);
      expect(result.percentageScore, 100);
      expect(result.category, HealthCategory.excellent);
      for (final value in result.categoryScores.values) {
        expect(value, 100);
      }
    });

    test('zero-score options are scored, not treated as unanswered', () async {
      // Best everywhere except "No, never" (0) for gut support: 334 - 10.
      final quiz = _answerAll(_best)..selectAnswer('c6q2', _a('c6q2', 'c6q2g'));
      final result = await quiz.calculateResult();
      expect(result.rawScore, 324);
      // (324 - 58) / 276 * 100 = 96.38
      expect(result.percentageScore, 96);
      expect(result.categoryScores['Digestive & Urinary Health'], 80);
    });

    test('a mixed answer set follows (earned - min) / (max - min)', () async {
      // The first listed option for every scored question — a spread of
      // low, middle and high scores across all eight areas.
      final quiz = _answerAll((q) => q.answers.first);
      final result = await quiz.calculateResult();
      expect(result.rawScore, 100);
      // (100 - 58) / 276 * 100 = 15.22
      expect(result.percentageScore, 15);
      expect(result.category, HealthCategory.critical);

      const expected = {
        'Skin & Coat Health': 25.0,
        'Activity & Fitness Level': 36.0,
        'Oral, Vision & Hearing': 4 / 30 * 100,
        'Behavior & Mental Wellness': 8 / 56 * 100,
        'Sleep & Nutrition': 12 / 36 * 100,
        'Digestive & Urinary Health': 32.0,
        'Physical & Internal Health': 8.0,
        'Medical & Lifestyle Tracking': 34 / 46 * 100,
      };
      expect(result.categoryScores.keys, expected.keys);
      for (final entry in expected.entries) {
        expect(
          result.categoryScores[entry.key],
          closeTo(entry.value, 1e-9),
          reason: entry.key,
        );
      }
    });

    test('the re-weighted sleep and body-shape answers', () async {
      // 10-14 hours of sleep is now the best answer (6) and under 10 the
      // worst (2); ideal shape now outscores lean and muscular (8 vs 7).
      final quiz = _answerAll(_best);
      expect(_best(_q('c5q1')).id, 'c5q1b');
      expect(_best(_q('c7q2')).id, 'c7q2c');

      quiz
        ..selectAnswer('c5q1', _a('c5q1', 'c5q1c'))
        ..selectAnswer('c7q2', _a('c7q2', 'c7q2d'));
      final result = await quiz.calculateResult();
      expect(result.rawScore, 334 - 4 - 1);
      // (329 - 58) / 276 * 100 = 98.19
      expect(result.percentageScore, 98);
    });

    test('an unanswered scored question counts as its lowest option', () {
      final quiz = _answerAll(_best);
      final all = quiz.fitnessPercent;
      expect(all, 100);

      // Fresh provider, everything answered except c6q2: its floor is 0.
      final partial = QuizProvider();
      for (final q in allQuestions.where((q) => q.countsTowardScore)) {
        if (q.id != 'c6q2') partial.selectAnswer(q.id, _best(q));
      }
      expect(partial.fitnessPercent, 96);
    });
  });

  group('category 9 is informational', () {
    test(
      'never changes the fitness percentage or the category scores',
      () async {
        final baseline = _answerAll((q) => q.answers.first);
        final expected = baseline.fitnessPercent;

        final quiz = _answerAll((q) => q.answers.first);
        final info = healthCategories.last;
        expect(info.id, 'additional_info');
        expect(info.maxScore, 0);
        expect(info.minScore, 0);
        for (final q in info.questions) {
          if (q.isMulti) {
            for (final a in q.answers) {
              quiz.toggleMultiAnswer(q.id, a);
            }
          } else {
            quiz.selectAnswer(q.id, q.answers.last);
          }
          if (q.hasFollowUp) quiz.setTextFieldValue(q.id, 'notes');
        }

        expect(quiz.fitnessPercent, expected);
        final result = await quiz.calculateResult();
        expect(result.percentageScore, expected);
        expect(
          result.categoryScores,
          isNot(contains('Additional Information')),
        );
        expect(result.categoryScores, hasLength(8));
      },
    );
  });

  group('multi-select and follow-ups', () {
    test('several concerns can be picked and unpicked', () {
      final quiz = QuizProvider();
      final q = _q('c9q3');
      quiz
        ..toggleMultiAnswer(q.id, q.answers[0])
        ..toggleMultiAnswer(q.id, q.answers[2])
        ..toggleMultiAnswer(q.id, q.answers[5]);
      expect(quiz.multiSelectionFor(q.id), {'c9q3a', 'c9q3c', 'c9q3f'});
      expect(quiz.isOptionSelected(q, q.answers[2]), isTrue);

      quiz.toggleMultiAnswer(q.id, q.answers[2]);
      expect(quiz.multiSelectionFor(q.id), {'c9q3a', 'c9q3f'});
      expect(quiz.isOptionSelected(q, q.answers[2]), isFalse);
    });

    test('answers, picks and follow-up text survive a restart', () async {
      final quiz = QuizProvider();
      await quiz.init();
      quiz.bindPet('pet-1');
      quiz
        ..selectAnswer('c6q2', _a('c6q2', 'c6q2e'))
        ..setTextFieldValue('c6q2', 'Probiotic powder')
        ..selectAnswer('c8q2', _a('c8q2', 'c8q2c'))
        ..setTextFieldValue('c8q2', '01 / 11 / 2026 — Drontal')
        ..toggleMultiAnswer('c9q3', _a('c9q3', 'c9q3b'))
        ..toggleMultiAnswer('c9q3', _a('c9q3', 'c9q3e'));
      // Progress saves are fire-and-forget; let them land.
      await Future<void>.delayed(Duration.zero);

      final restored = QuizProvider();
      await restored.init();
      restored.bindPet('pet-1');

      expect(restored.selectedAnswerFor('c6q2')?.id, 'c6q2e');
      expect(restored.textFieldValueFor('c6q2'), 'Probiotic powder');
      expect(restored.selectedAnswerFor('c8q2')?.id, 'c8q2c');
      expect(restored.selectedAnswerFor('c8q2')?.score, 6);
      expect(restored.textFieldValueFor('c8q2'), '01 / 11 / 2026 — Drontal');
      expect(restored.multiSelectionFor('c9q3'), {'c9q3b', 'c9q3e'});
    });
    testWidgets('follow-up captions and hints are shown whole on a phone', (
      tester,
    ) async {
      // 360 dp is the narrowest common Android width. The client's longer
      // captions ("Date of last deworming / flea-tick treatment and brand")
      // used to end in an ellipsis on a single line.
      tester.view.physicalSize = const Size(360, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // Measured in the app's real face: the test font's square glyphs are
      // far wider than Manrope and would report overflow that never happens.
      await tester.runAsync(
        () => (FontLoader(
          'Manrope',
        )..addFont(rootBundle.load('assets/fonts/Manrope.ttf'))).load(),
      );

      for (final q in allQuestions.where((q) => q.hasFollowUp)) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: QuestionCard(
                  question: q,
                  number: 1,
                  isSelected: (_) => false,
                  onSelect: (_) {},
                  onFollowChanged: (_) {},
                ),
              ),
            ),
          ),
        );

        for (final text in [q.followLabel!.toUpperCase(), q.followHint!]) {
          final finder = find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText() == text,
          );
          expect(finder, findsOneWidget, reason: '${q.id}: $text');
          expect(
            tester.renderObject<RenderParagraph>(finder).didExceedMaxLines,
            isFalse,
            reason: '${q.id} cut off: $text',
          );
        }
      }
    });
  });

  group('records saved under the previous questionnaire', () {
    test(
      'an in-progress draft keeps every answer whose id still exists',
      () async {
        // Exactly the payload the previous release wrote, including option ids
        // the approved questionnaire retired (c6q2a-d).
        SharedPreferences.setMockInitialValues({
          'quiz_state': jsonEncode({
            'history': [],
            'drafts': {
              'pet-1': {
                'categoryIndex': 5,
                'answers': {
                  'c1q1': 'c1q1d',
                  'c5q1': 'c5q1c',
                  'c5q3': 'c5q3b',
                  'c6q2': 'c6q2d',
                  'c8q1': 'c8q1b',
                  'c8q2': 'c8q2a',
                },
                'multi': {
                  'c9q3': ['c9q3a'],
                },
                'texts': {'c8q2': '01 / 01 / 2026'},
              },
            },
          }),
        });

        final quiz = QuizProvider();
        await quiz.init();
        quiz.bindPet('pet-1');

        // Unchanged question: carried over as it was.
        expect(quiz.selectedAnswerFor('c1q1')?.id, 'c1q1d');
        // Same option, re-scored by the client: it now counts at its new value.
        expect(quiz.selectedAnswerFor('c5q1')?.text, 'Less than 10 hours');
        expect(quiz.selectedAnswerFor('c5q1')?.score, 2);
        expect(quiz.selectedAnswerFor('c5q3')?.score, 8);
        // Same option with the client's new wording.
        expect(quiz.selectedAnswerFor('c8q1')?.text, 'Unvaccinated');
        expect(quiz.selectedAnswerFor('c8q2')?.text, 'Yes, both regularly');
        // A retired option is dropped, never mapped onto a different one: the
        // question is simply unanswered and has to be answered again.
        expect(quiz.selectedAnswerFor('c6q2'), isNull);
        expect(quiz.isCategoryComplete(5), isFalse);
        // Free text and multi-select picks are untouched.
        expect(quiz.textFieldValueFor('c8q2'), '01 / 01 / 2026');
        expect(quiz.multiSelectionFor('c9q3'), {'c9q3a'});
        expect(quiz.currentCategoryIndex, 5);
        expect(quiz.hasResumableProgress, isTrue);
      },
    );

    test('a completed report keeps the score it was given', () async {
      // Reports store their computed result, not the answers behind it, so a
      // questionnaire update cannot silently rescore history.
      final old = ScoreResult(
        rawScore: 201,
        maxPossibleScore: 328,
        percentageScore: 51,
        category: HealthCategory.good,
        categoryScores: const {
          'Skin & Coat Health': 75,
          'Sleep & Nutrition': 62.5,
          'Digestive & Urinary Health': 41.6,
        },
        completedAt: DateTime(2026, 10, 1, 9, 30),
        petId: 'pet-1',
      );
      SharedPreferences.setMockInitialValues({
        'quiz_state': jsonEncode({
          'history': [old.toJson()],
          'drafts': {},
        }),
      });

      final quiz = QuizProvider();
      await quiz.init();
      quiz.bindPet('pet-1');

      final loaded = quiz.result!;
      expect(loaded.rawScore, 201);
      expect(loaded.maxPossibleScore, 328);
      expect(loaded.percentageScore, 51);
      expect(loaded.category, HealthCategory.good);
      expect(loaded.categoryScores, old.categoryScores);
      expect(quiz.reportByIdentity(QuizProvider.identityOf(old)), isNotNull);
    });
  });

  group('report and PDF show the same numbers', () {
    Future<ScoreResult> scoredMix() async {
      final quiz = _answerAll((q) => q.answers.first)
        ..selectAnswer('c6q2', _a('c6q2', 'c6q2e'))
        ..selectAnswer('c8q1', _a('c8q1', 'c8q1c'));
      return quiz.calculateResult();
    }

    test(
      'the PDF prints the result the screen shows, in screen order',
      () async {
        final result = await scoredMix();
        expect(
          ReportPdf.categoriesForReport(result).map((e) => (e.key, e.value)),
          orderedCategoryScores(
            result.categoryScores,
          ).map((e) => (e.key, e.value)),
        );
        expect(
          ReportPdf.categoriesForReport(result).map((e) => e.key),
          healthCategories.take(8).map((c) => c.name),
        );
      },
    );

    test(
      'the emulator QA answer set: 91% on the screen and in the PDF',
      () async {
        // The answers used for the on-device pass: best everywhere except the
        // client's new or re-weighted options below. 334 - 4 - 2 - 10 - 6 - 4.
        final quiz = _answerAll(_best)
          ..selectAnswer('c4q1', _a('c4q1', 'c4q1b'))
          ..selectAnswer('c5q3', _a('c5q3', 'c5q3c'))
          ..selectAnswer('c5q4', _a('c5q4', 'c5q4d'))
          ..selectAnswer('c6q2', _a('c6q2', 'c6q2g'))
          ..selectAnswer('c8q1', _a('c8q1', 'c8q1c'))
          ..selectAnswer('c8q2', _a('c8q2', 'c8q2c'))
          ..selectAnswer('c8q4', _a('c8q4', 'c8q4b'));
        final result = await quiz.calculateResult();

        expect(result.rawScore, 308);
        expect(result.percentageScore, 91);
        expect(result.category, HealthCategory.excellent);
        // Rounded the way both the report screen and the PDF print them.
        expect(
          {
            for (final e in ReportPdf.categoriesForReport(result))
              e.key: e.value.round(),
          },
          {
            'Skin & Coat Health': 100,
            'Activity & Fitness Level': 100,
            'Oral, Vision & Hearing': 100,
            'Behavior & Mental Wellness': 93,
            'Sleep & Nutrition': 94,
            'Digestive & Urinary Health': 80,
            'Physical & Internal Health': 100,
            'Medical & Lifestyle Tracking': 78,
          },
        );

        final doc = await ReportPdf.compose(
          result: result,
          generatedAt: DateTime(2026, 12, 8, 10),
        );
        final bytes = await doc.save();
        expect(doc.document.pdfPageList.pages, hasLength(1));
        final dir = Platform.environment['PDF_PREVIEW_DIR'];
        if (dir != null) {
          File('$dir/emulator-qa-91.pdf').writeAsBytesSync(bytes);
        }
      },
    );

    test('the PDF of a real result is one A4 page', () async {
      final result = await scoredMix();
      final doc = await ReportPdf.compose(
        result: result,
        generatedAt: DateTime(2026, 12, 8, 10),
      );
      await doc.save();
      expect(doc.document.pdfPageList.pages, hasLength(1));
    });

    testWidgets('the report screen shows the stored percentage', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final quiz = _answerAll((q) => q.answers.first)
        ..selectAnswer('c6q2', _a('c6q2', 'c6q2e'))
        ..selectAnswer('c8q1', _a('c8q1', 'c8q1c'));
      late ScoreResult result;
      await tester.runAsync(() async => result = await quiz.calculateResult());

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: quiz),
            ChangeNotifierProvider(create: (_) => AppStartupProvider()),
            ChangeNotifierProvider(create: (_) => PetInfoProvider()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: ReportCardScreen(
              reportIdentity: QuizProvider.identityOf(result),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('${result.percentageScore}'), findsWidgets);
    });
  });
}
