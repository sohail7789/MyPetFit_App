import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mypetfit_app/models/pet_info.dart';
import 'package:mypetfit_app/models/score_result.dart';
import 'package:mypetfit_app/services/report_pdf.dart';
import 'package:pdf/pdf.dart';

/// The report card is a single A4 sheet. These cases pin that down for the
/// shapes of report most likely to push it over: long names, every
/// category, full owner details, and both ends of the scale.
///
/// The document is still a MultiPage, so content that did not fit would
/// flow onto a second page rather than being clipped — which is exactly
/// what the page count below would catch. Free-text fields are bounded in
/// the PDF, so no input can reach that point.
///
/// Set PDF_PREVIEW_DIR to also write each case to disk for a visual check.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const eight = [
    'Skin & Coat Health',
    'Activity & Fitness Level',
    'Oral, Vision & Hearing',
    'Behavior & Mental Wellness',
    'Sleep & Nutrition',
    'Digestive & Urinary Health',
    'Physical & Internal Health',
    'Medical & Lifestyle Tracking',
  ];

  ScoreResult result(int percent, List<double> scores, {int? extra}) =>
      ScoreResult(
        rawScore: percent,
        maxPossibleScore: 100,
        percentageScore: percent,
        category: ScoreResult.calculate(
          rawScore: percent,
          minPossibleScore: 0,
          maxPossibleScore: 100,
        ).category,
        categoryScores: {
          for (var i = 0; i < eight.length; i++) eight[i]: scores[i],
          if (extra != null) 'Additional Information': extra.toDouble(),
        },
        completedAt: DateTime(2026, 11, 27, 16, 45),
      );

  PetInfo pet({
    String name = 'Raju',
    String breed = 'Labrador Retriever',
    double weight = 28,
    double height = 58,
    String? chip,
  }) =>
      PetInfo(
        id: 'p1',
        name: name,
        breed: breed,
        ageYears: 4,
        ageMonths: 6,
        gender: PetGender.male,
        weightKg: weight,
        heightCm: height,
        microchipNumber: chip,
        updatedAt: DateTime.utc(2026, 1, 1),
      );

  final owner = OwnerInfo(
    name: 'Aarav Sharma',
    contactNumber: '+91 90000 11111',
    email: 'owner.name@example.com',
    vetName: 'Dr Meera Rao, Happy Paws Veterinary Clinic',
    vetContact: '+91 90000 00000',
    updatedAt: DateTime.utc(2026, 1, 1),
  );

  final cases = <String, Future<PdfDocument> Function()>{
    'normal': () => _doc(
          result(64, [72, 55, 80, 61, 48, 70, 66, 59]),
          pet: pet(),
          owner: owner,
        ),
    'low-score': () => _doc(
          result(18, [5, 22, 0, 30, 12, 19, 8, 26]),
          pet: pet(),
        ),
    'high-score': () => _doc(
          result(96, [100, 92, 95, 99, 90, 97, 100, 94]),
          pet: pet(),
          owner: owner,
        ),
    'long-names-and-every-field': () => _doc(
          result(41, [35, 47, 52, 28, 61, 39, 44, 50]),
          pet: pet(
            name: 'Sir Bartholomew Maximilian Fluffington the Third',
            breed: 'Rhodesian Ridgeback and Anatolian Shepherd mix',
            chip: '900123456789012',
          ),
          owner: owner,
        ),
    // A report filed under an older questionnaire can carry a ninth area;
    // it still prints, and still on one sheet for an ordinary pet.
    'legacy-ninth-category': () => _doc(
          result(58, [62, 55, 49, 70, 58, 66, 51, 60], extra: 70),
          pet: pet(),
          owner: owner,
        ),
    'missing-optional-pet-info': () => _doc(
          result(52, [50, 50, 50, 50, 50, 50, 50, 50]),
          pet: pet(breed: '', weight: 0, height: 0),
        ),
    'no-pet-no-owner': () => _doc(result(77, [80, 70, 75, 78, 72, 81, 74, 79])),
  };

  for (final entry in cases.entries) {
    test('${entry.key}: exactly one A4 portrait page', () async {
      final pdf = await entry.value();
      final pages = pdf.pdfPageList.pages;

      final dir = Platform.environment['PDF_PREVIEW_DIR'];
      if (dir != null) {
        File('$dir/${entry.key}.pdf').writeAsBytesSync(await pdf.save());
      }

      expect(pages, hasLength(1));
      final format = pages.single.pageFormat;
      expect(format.width, closeTo(PdfPageFormat.a4.width, 0.01));
      expect(format.height, closeTo(PdfPageFormat.a4.height, 0.01));
      expect(format.height, greaterThan(format.width));
    });
  }

  test('every severity band prints on one page', () async {
    for (final percent in [0, 10, 35, 60, 85, 100]) {
      final pdf = await _doc(
        result(percent, List.filled(8, percent.toDouble())),
        pet: pet(),
        owner: owner,
      );
      expect(
        pdf.pdfPageList.pages,
        hasLength(1),
        reason: 'overflowed at $percent%',
      );
    }
  });

  test('the longest possible details still fit on one sheet', () async {
    // Beyond anything the live questionnaire produces: a ninth legacy area
    // on top of pet and owner details far longer than any real value. The
    // forms set no length limit, so the PDF bounds each free-text field;
    // the sheet stays one page and the disclaimer stays on it.
    final huge = 'Wolfeschlegelsteinhausenbergerdorff ' * 12;
    final pdf = await _doc(
      result(41, [35, 47, 52, 28, 61, 39, 44, 50], extra: 70),
      pet: pet(name: huge, breed: huge, chip: '9' * 80),
      owner: OwnerInfo(
        name: huge,
        contactNumber: '+91 ${'9' * 60}',
        email: '${'a' * 120}@${'b' * 120}.example.com',
        vetName: huge,
        vetContact: huge,
        updatedAt: DateTime.utc(2026, 1, 1),
      ),
    );
    final dir = Platform.environment['PDF_PREVIEW_DIR'];
    if (dir != null) {
      File('$dir/extreme-lengths.pdf').writeAsBytesSync(await pdf.save());
    }
    expect(pdf.pdfPageList.pages, hasLength(1));
  });

  group('free-text bounds', () {
    test('short values are printed unchanged', () {
      expect(ReportPdf.clip('Raju', ReportPdf.maxNameChars), 'Raju');
      final exact = 'x' * ReportPdf.maxNameChars;
      expect(ReportPdf.clip(exact, ReportPdf.maxNameChars), exact);
    });

    test('long values are cut to the limit with an ellipsis', () {
      final cut = ReportPdf.clip('y' * 200, ReportPdf.maxNameChars);
      expect(cut.length, ReportPdf.maxNameChars);
      expect(cut, endsWith('...'));
    });

    test('never splits a character outside the basic plane', () {
      final cut = ReportPdf.clip('🐶' * 40, 10);
      expect(cut, '${'🐶' * 7}...');
    });
  });

  test('the disclaimer wording is the existing one', () {
    expect(ReportPdf.disclaimer, contains('not a veterinary diagnosis'));
    expect(
      ReportPdf.disclaimer,
      contains('does not replace clinical examination or testing'),
    );
  });
}

Future<PdfDocument> _doc(
  ScoreResult result, {
  PetInfo? pet,
  OwnerInfo? owner,
}) async {
  final doc = await ReportPdf.compose(
    result: result,
    pet: pet,
    owner: owner,
    generatedAt: DateTime(2026, 11, 27, 17, 5),
  );
  // Pages are laid out on save.
  await doc.save();
  return doc.document;
}
