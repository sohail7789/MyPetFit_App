import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' show Color, Rect;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../config/theme.dart';
import '../data/category_order.dart';
import '../models/pet_info.dart';
import '../models/score_band.dart';
import '../models/score_result.dart';

/// Builds the fitness report card as a PDF and hands it to the platform
/// share sheet or print dialog.
///
/// This is the artefact the owner takes to the vet, so it is laid out as a
/// one-page document rather than a screenshot of the app: brand and dates
/// across the top, the overall score beside the pet's details, every
/// category in a two-column grid, then what to do next and the disclaimer.
///
/// [build] is the single source of the document. Sharing and printing both
/// go through it, so a mailed copy and a printed one can never differ.
///
/// The page is still a [pw.MultiPage]. Every realistic report fits on one A4
/// sheet (the tests pin that down for long names, nine categories and full
/// owner details); if something ever did not, the overflow would continue on
/// a second page rather than being clipped off the first. Losing a line of a
/// health record silently is worse than a second sheet.
class ReportPdf {
  ReportPdf._();

  /// Cached across calls: parsing the two faces costs ~30ms each time.
  static pw.Font? _regular;
  static pw.Font? _bold;
  static pw.MemoryImage? _mark;

  static const _ink = PdfColor.fromInt(0xFF2A2C5A);
  static const _bodyStrong = PdfColor.fromInt(0xFF4A4A72);
  static const _body = PdfColor.fromInt(0xFF6B6D8F);
  static const _muted = PdfColor.fromInt(0xFF8A8AA6);
  static const _action = PdfColor.fromInt(0xFF46437F);
  static const _start = PdfColor.fromInt(0xFF8E4F7C);
  static const _rule = PdfColor.fromInt(0xFFE6E4EF);
  static const _track = PdfColor.fromInt(0xFFEFECF5);
  static const _panel = PdfColor.fromInt(0xFFF8F7FB);

  /// The paw-and-heart mark, cut from the approved logo (assets/v3/logo.png)
  /// without the wordmark: at header size the logo's own tagline would print
  /// too small to read, so the name and tagline are set as text beside it.
  static const markAsset = 'assets/pdf/logo-mark.png';

  static const _tagline = 'Intelligent Care for Lifelong Pet Health';

  /// The disclaimer printed on every report. Wording unchanged from the
  /// previous layout.
  @visibleForTesting
  static const disclaimer =
      'This report is generated from an owner-completed questionnaire. '
      'It is a screening aid, not a veterinary diagnosis, and does not '
      'replace clinical examination or testing.';

  static Future<void> _loadAssets() async {
    _regular ??= pw.Font.ttf(
      await rootBundle.load('assets/pdf/Manrope-Regular.ttf'),
    );
    _bold ??= pw.Font.ttf(
      await rootBundle.load('assets/pdf/Manrope-ExtraBold.ttf'),
    );
    _mark ??= pw.MemoryImage(
      (await rootBundle.load(markAsset)).buffer.asUint8List(),
    );
  }

  /// Renders the report and returns the PDF bytes.
  /// [generatedAt] stamps the footer. Injectable so the document is
  /// reproducible in a test; production leaves it to the clock.
  static Future<List<int>> build({
    required ScoreResult result,
    PetInfo? pet,
    OwnerInfo? owner,
    DateTime? generatedAt,
  }) async {
    final doc = await compose(
      result: result,
      pet: pet,
      owner: owner,
      generatedAt: generatedAt,
    );
    return doc.save();
  }

  /// The document before it is serialised, so a test can count its pages
  /// and read their format after `save()`.
  @visibleForTesting
  static Future<pw.Document> compose({
    required ScoreResult result,
    PetInfo? pet,
    OwnerInfo? owner,
    DateTime? generatedAt,
  }) async {
    await _loadAssets();
    final stampedAt = generatedAt ?? DateTime.now();

    final doc = pw.Document(
      title: 'MyPetFit Fitness Report Card',
      author: 'MyPetFit',
    );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(34, 26, 34, 20),
        theme: pw.ThemeData.withFont(base: _regular!, bold: _bold!),
        footer: (context) => _footer(context, stampedAt),
        build: (context) => [
          _header(result),
          pw.SizedBox(height: 12),
          _hero(result, pet, owner),
          pw.SizedBox(height: 12),
          _categories(result),
          pw.SizedBox(height: 6),
          _nextSteps(result),
        ],
      ),
    );

    return doc;
  }

  /// Builds the PDF and hands it to the platform print dialog.
  ///
  /// Separate from [share] rather than folded into it: the share sheet is
  /// how a report reaches a vet over WhatsApp or mail, and printing is how
  /// it reaches a clinic file. Nothing about the document differs: the same
  /// [build] produces both, so a printed copy and a shared one can never
  /// disagree.
  ///
  /// Returns false when the user dismisses the dialog without printing, and
  /// on the platforms where printing is unavailable.
  static Future<bool> printDocument({
    required ScoreResult result,
    PetInfo? pet,
    OwnerInfo? owner,
  }) async {
    final bytes = await build(result: result, pet: pet, owner: owner);

    return Printing.layoutPdf(
      name: documentName(result: result, pet: pet),
      onLayout: (_) async => Uint8List.fromList(bytes),
    );
  }

  /// Whether this device can print at all.
  ///
  /// Android before API 19 and some desktop configurations cannot, and a
  /// print control that opens nothing is worse than one that is absent.
  static Future<bool> canPrint() => Printing.info().then((i) => i.canPrint);

  /// The document's filename, without extension.
  ///
  /// Shared by the share sheet and the print dialog so a report is filed
  /// under the same name however it leaves the app.
  @visibleForTesting
  static String documentName({required ScoreResult result, PetInfo? pet}) {
    final name = (pet?.name.trim().isNotEmpty ?? false)
        ? pet!.name.trim().replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
        : 'pet';
    return 'MyPetFit-report-$name-${_isoDate(result.completedAt)}';
  }

  /// Builds the PDF, writes it to a temp file and opens the share sheet.
  ///
  /// [origin] positions the sheet on iPad, where a share sheet without a
  /// source rect throws.
  static Future<void> share({
    required ScoreResult result,
    PetInfo? pet,
    OwnerInfo? owner,
    Rect? origin,
  }) async {
    final bytes = await build(result: result, pet: pet, owner: owner);

    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/${documentName(result: result, pet: pet)}.pdf',
    );
    await file.writeAsBytes(bytes, flush: true);

    final subject = (pet?.name.trim().isNotEmpty ?? false)
        ? "${pet!.name.trim()}'s MyPetFit report card"
        : 'MyPetFit fitness report card';

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/pdf')],
        subject: subject,
        text: '$subject — fitness score ${result.percentageScore}% '
            '(${result.category.label}).',
        sharePositionOrigin: origin,
      ),
    );
  }

  // -- Sections ---------------------------------------------------------

  /// Mark, name and tagline on the left; document title and the assessment
  /// time on the right; a two-tone brand rule underneath.
  static pw.Widget _header(ScoreResult result) {
    return pw.Column(
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Image(_mark!, width: 40, height: 42),
            pw.SizedBox(width: 10),
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.RichText(
                    text: pw.TextSpan(
                      style: pw.TextStyle(
                        fontSize: 20,
                        fontWeight: pw.FontWeight.bold,
                      ),
                      children: [
                        pw.TextSpan(
                          text: 'My',
                          style: const pw.TextStyle(color: _start),
                        ),
                        pw.TextSpan(
                          text: 'Pet',
                          style: const pw.TextStyle(color: _ink),
                        ),
                        pw.TextSpan(
                          text: 'Fit',
                          style: const pw.TextStyle(color: _start),
                        ),
                      ],
                    ),
                  ),
                  pw.SizedBox(height: 1),
                  pw.Text(
                    _tagline,
                    style: const pw.TextStyle(fontSize: 8.5, color: _muted),
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text(
                  'Fitness Report Card',
                  style: pw.TextStyle(
                    fontSize: 15,
                    fontWeight: pw.FontWeight.bold,
                    color: _ink,
                  ),
                ),
                pw.SizedBox(height: 3),
                pw.Text(
                  'Assessed ${assessedStamp(result.completedAt)}',
                  style: const pw.TextStyle(fontSize: 9, color: _body),
                ),
              ],
            ),
          ],
        ),
        pw.SizedBox(height: 12),
        pw.Row(
          children: [
            pw.Expanded(
              flex: 3,
              child: pw.Container(height: 2.5, color: _action),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Container(height: 2.5, color: _start),
            ),
          ],
        ),
      ],
    );
  }

  /// The overall score beside the pet's details, with owner and vet in a
  /// slim strip underneath when they are on file.
  static pw.Widget _hero(ScoreResult result, PetInfo? pet, OwnerInfo? owner) {
    final score = _scoreCard(result);
    final petCard = _petCard(pet);
    final ownerStrip = _ownerStrip(owner);

    return pw.Column(
      children: [
        if (petCard == null)
          score
        else
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(flex: 11, child: score),
              pw.SizedBox(width: 12),
              pw.Expanded(flex: 10, child: petCard),
            ],
          ),
        if (ownerStrip != null) ...[pw.SizedBox(height: 10), ownerStrip],
      ],
    );
  }

  static pw.Widget _scoreCard(ScoreResult result) {
    final band = result.category;
    final accent = _pdf(band.bandColor(AppColors.light));

    return pw.Container(
      padding: const pw.EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: pw.BoxDecoration(
        color: _pdf(band.bandTint(AppColors.light)),
        border: pw.Border.all(color: _pdf(band.bandLine(AppColors.light))),
        borderRadius: pw.BorderRadius.circular(14),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          _eyebrow('Overall assessment'),
          pw.SizedBox(height: 10),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              _ring(result.percentageScore.toDouble(), accent),
              pw.SizedBox(width: 14),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    _pill(band.label, accent, PdfColors.white, size: 9.5),
                    pw.SizedBox(height: 7),
                    pw.Text(
                      band.bandCopy,
                      style: const pw.TextStyle(
                        fontSize: 9.5,
                        color: _bodyStrong,
                        lineSpacing: 2.2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The overall score as a ring, filled clockwise from the top.
  static pw.Widget _ring(double percent, PdfColor accent) {
    const size = 80.0;
    const stroke = 8.0;
    final p = percent.clamp(0, 100) / 100;

    return pw.SizedBox(
      width: size,
      height: size,
      child: pw.Stack(
        alignment: pw.Alignment.center,
        children: [
          pw.CustomPaint(
            size: const PdfPoint(size, size),
            painter: (canvas, box) {
              final cx = box.x / 2;
              final cy = box.y / 2;
              final r = (math.min(box.x, box.y) - stroke) / 2;

              canvas
                ..setLineWidth(stroke)
                ..setStrokeColor(PdfColors.white)
                ..drawEllipse(cx, cy, r, r)
                ..strokePath();

              if (p <= 0) return;
              canvas
                ..setStrokeColor(accent)
                ..setLineCap(PdfLineCap.round);
              if (p >= 0.999) {
                canvas
                  ..drawEllipse(cx, cy, r, r)
                  ..strokePath();
                return;
              }
              // PDF space is y-up: the top of the ring is (cx, cy + r), and
              // clockwise means x grows with sin and y shrinks with cos.
              final angle = 2 * math.pi * p;
              canvas
                ..moveTo(cx, cy + r)
                ..bezierArc(
                  cx,
                  cy + r,
                  r,
                  r,
                  cx + r * math.sin(angle),
                  cy + r * math.cos(angle),
                  large: p > 0.5,
                  sweep: false,
                )
                ..strokePath();
            },
          ),
          pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            children: [
              pw.Text(
                '${percent.round()}%',
                style: pw.TextStyle(
                  fontSize: 22,
                  fontWeight: pw.FontWeight.bold,
                  color: _ink,
                ),
              ),
              pw.Text(
                'SCORE',
                style: pw.TextStyle(
                  fontSize: 6.5,
                  fontWeight: pw.FontWeight.bold,
                  color: _muted,
                  letterSpacing: 1.2,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The pet's details. Name and breed take the full width, since they are
  /// the two values long enough to wrap; the short ones pair up. Null when
  /// no pet is attached to the report.
  static pw.Widget? _petCard(PetInfo? pet) {
    if (pet == null) return null;

    final pairs = <List<String>>[
      ['Species', pet.species.label],
      ['Age', pet.ageDisplay],
      ['Sex', pet.gender == PetGender.male ? 'Male' : 'Female'],
      if (pet.weightKg > 0) ['Weight', '${pet.weightKg.toStringAsFixed(1)} kg'],
      if (pet.heightCm > 0) ['Height', '${pet.heightCm.toStringAsFixed(0)} cm'],
      if (pet.microchipNumber?.trim().isNotEmpty ?? false)
        ['Microchip', _clip(pet.microchipNumber!.trim(), maxShortChars)],
    ];

    return _card(
      title: 'Pet details',
      children: [
        _field(['Name', _clip(_orNotRecorded(pet.name), maxNameChars)]),
        pw.SizedBox(height: 7),
        _field(['Breed', _clip(_orNotRecorded(pet.breed), maxBreedChars)]),
        for (var i = 0; i < pairs.length; i += 2)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 7),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(child: _field(pairs[i])),
                pw.SizedBox(width: 10),
                pw.Expanded(
                  child: i + 1 < pairs.length
                      ? _field(pairs[i + 1])
                      : pw.SizedBox(),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Owner contact and the vet on one wrapping line. Null when none of it
  /// is on file.
  static pw.Widget? _ownerStrip(OwnerInfo? owner) {
    if (owner == null) return null;

    final items = <List<String>>[
      if (owner.name.trim().isNotEmpty)
        ['Owner', _clip(owner.name.trim(), maxNameChars)],
      if (owner.contactNumber.trim().isNotEmpty)
        ['Phone', _clip(owner.contactNumber.trim(), maxShortChars)],
      if (owner.email.trim().isNotEmpty)
        ['Email', _clip(owner.email.trim(), maxEmailChars)],
      if (owner.vetName?.trim().isNotEmpty ?? false)
        ['Vet', _clip(_join([owner.vetName, owner.vetContact]), maxVetChars)],
    ];
    if (items.isEmpty) return null;

    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.fromLTRB(14, 8, 14, 8),
      decoration: pw.BoxDecoration(
        color: _panel,
        border: pw.Border.all(color: _rule),
        borderRadius: pw.BorderRadius.circular(10),
      ),
      child: pw.Wrap(
        spacing: 16,
        runSpacing: 4,
        crossAxisAlignment: pw.WrapCrossAlignment.center,
        children: [
          _eyebrow('Owner & vet'),
          for (final item in items)
            pw.RichText(
              text: pw.TextSpan(
                style: const pw.TextStyle(fontSize: 8.5, color: _muted),
                children: [
                  pw.TextSpan(text: '${item[0]}  '),
                  pw.TextSpan(
                    text: item[1],
                    style: pw.TextStyle(
                      fontWeight: pw.FontWeight.bold,
                      color: _bodyStrong,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static pw.Widget _card({
    required String title,
    required List<pw.Widget> children,
  }) =>
      pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: pw.BoxDecoration(
          color: _panel,
          border: pw.Border.all(color: _rule),
          borderRadius: pw.BorderRadius.circular(14),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [_eyebrow(title), pw.SizedBox(height: 8), ...children],
        ),
      );

  static pw.Widget _field(List<String> field) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            field[0].toUpperCase(),
            style: pw.TextStyle(
              fontSize: 6.5,
              fontWeight: pw.FontWeight.bold,
              color: _muted,
              letterSpacing: 0.8,
            ),
          ),
          pw.SizedBox(height: 1.5),
          pw.Text(
            field[1],
            style: pw.TextStyle(
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
              color: _ink,
            ),
          ),
        ],
      );

  /// Every category in questionnaire order, two to a row.
  static pw.Widget _categories(ScoreResult result) {
    final categories = categoriesForReport(result);

    final rows = <pw.Widget>[];
    for (var i = 0; i < categories.length; i += 2) {
      rows.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 5),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: _categoryCard(
                  categories[i].key,
                  categories[i].value,
                ),
              ),
              pw.SizedBox(width: 8),
              pw.Expanded(
                child: i + 1 < categories.length
                    ? _categoryCard(
                        categories[i + 1].key,
                        categories[i + 1].value,
                      )
                    : pw.SizedBox(),
              ),
            ],
          ),
        ),
      );
    }

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Text(
              'Category breakdown',
              style: pw.TextStyle(
                fontSize: 13,
                fontWeight: pw.FontWeight.bold,
                color: _ink,
              ),
            ),
            pw.SizedBox(width: 8),
            pw.Expanded(
              child: pw.Text(
                'Every scored area, in the order the app shows them',
                style: const pw.TextStyle(fontSize: 8.5, color: _muted),
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 7),
        if (categories.isEmpty)
          pw.Text(
            'This report was saved before category scores were recorded.',
            style: const pw.TextStyle(fontSize: 9.5, color: _body),
          )
        else
          ...rows,
      ],
    );
  }

  /// One category: name and percentage, then the bar with its band beside
  /// it. The band and bar colour come from the same helpers the report
  /// screen uses, so the paper and the phone agree.
  static pw.Widget _categoryCard(String name, double percent) {
    final clamped = percent.clamp(0, 100).toDouble();
    final accent = _pdf(categoryBarColor(AppColors.light, clamped));
    final band = bandForPercent(clamped);

    return pw.Container(
      padding: const pw.EdgeInsets.fromLTRB(11, 6, 11, 6),
      decoration: pw.BoxDecoration(
        color: PdfColors.white,
        border: pw.Border.all(color: _rule),
        borderRadius: pw.BorderRadius.circular(10),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Text(
                  name,
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                    color: _ink,
                  ),
                ),
              ),
              pw.SizedBox(width: 6),
              pw.Text(
                '${clamped.round()}%',
                style: pw.TextStyle(
                  fontSize: 11,
                  fontWeight: pw.FontWeight.bold,
                  color: accent,
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 5),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Expanded(child: _bar(clamped, accent)),
              pw.SizedBox(width: 8),
              // The band beside the bar, so a scanned column of cards reads
              // as words rather than as numbers needing a key.
              _pill(
                band.label,
                _pdf(band.bandTint(AppColors.light)),
                _pdf(band.bandColor(AppColors.light)),
                size: 7.5,
              ),
            ],
          ),
        ],
      ),
    );
  }

  static pw.Widget _bar(double percent, PdfColor accent) {
    const height = 6.0;
    final radius = pw.BorderRadius.circular(3);
    // A visible sliver at 0% so an empty category still reads as a bar.
    // Flex weights out of 1000 because the pdf widget set has no fractional
    // sizing.
    final filled = (percent * 10).round().clamp(6, 1000);
    final rest = 1000 - filled;

    return pw.Stack(
      children: [
        pw.Container(
          height: height,
          width: double.infinity,
          decoration: pw.BoxDecoration(color: _track, borderRadius: radius),
        ),
        pw.Row(
          children: [
            pw.Expanded(
              flex: filled,
              child: pw.Container(
                height: height,
                decoration:
                    pw.BoxDecoration(color: accent, borderRadius: radius),
              ),
            ),
            if (rest > 0)
              pw.Expanded(flex: rest, child: pw.SizedBox(height: height)),
          ],
        ),
      ],
    );
  }

  static pw.Widget _nextSteps(ScoreResult result) {
    return pw.Container(
      width: double.infinity,
      decoration: pw.BoxDecoration(
        color: _panel,
        border: pw.Border.all(color: _rule),
        borderRadius: pw.BorderRadius.circular(12),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          // Brand accent down the leading edge.
          pw.Container(
            width: 4,
            height: 40,
            margin: const pw.EdgeInsets.fromLTRB(12, 12, 0, 0),
            decoration: pw.BoxDecoration(
              color: _start,
              borderRadius: pw.BorderRadius.circular(2),
            ),
          ),
          pw.Expanded(
            child: pw.Padding(
              padding: const pw.EdgeInsets.fromLTRB(12, 10, 16, 10),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'What to do next',
                    style: pw.TextStyle(
                      fontSize: 12,
                      fontWeight: pw.FontWeight.bold,
                      color: _ink,
                    ),
                  ),
                  pw.SizedBox(height: 5),
                  pw.Text(
                    result.category.bandAdvice,
                    style: const pw.TextStyle(
                      fontSize: 10,
                      color: _bodyStrong,
                      lineSpacing: 2.5,
                    ),
                  ),
                  pw.SizedBox(height: 7),
                  pw.Container(height: 0.8, color: _rule),
                  pw.SizedBox(height: 6),
                  // In the same card as the advice it qualifies, so it can
                  // never be stranded apart from it.
                  pw.RichText(
                    text: pw.TextSpan(
                      style: const pw.TextStyle(
                        fontSize: 8,
                        color: _body,
                        lineSpacing: 1.8,
                      ),
                      children: [
                        pw.TextSpan(
                          text: 'Medical disclaimer  ',
                          style: pw.TextStyle(
                            fontWeight: pw.FontWeight.bold,
                            color: _bodyStrong,
                          ),
                        ),
                        const pw.TextSpan(text: disclaimer),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _footer(pw.Context context, DateTime stampedAt) {
    const style = pw.TextStyle(fontSize: 8, color: _muted);
    return pw.Container(
      margin: const pw.EdgeInsets.only(top: 8),
      padding: const pw.EdgeInsets.only(top: 6),
      decoration: const pw.BoxDecoration(
        border: pw.Border(top: pw.BorderSide(color: _rule, width: 0.8)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text('MyPetFit · $_tagline', style: style),
          // When the document was produced, which is not when the
          // assessment was taken: a vet handed a printout needs both, and
          // only the assessment time appears in the header. The page number
          // shows only if a report ever runs past one sheet.
          pw.Text(
            [
              'Generated ${generationStamp(stampedAt)}',
              if (context.pagesCount > 1)
                'Page ${context.pageNumber} of ${context.pagesCount}',
            ].join('  ·  '),
            style: style,
          ),
        ],
      ),
    );
  }

  static pw.Widget _eyebrow(String text) => pw.Text(
        text.toUpperCase(),
        style: pw.TextStyle(
          fontSize: 7.5,
          fontWeight: pw.FontWeight.bold,
          color: _muted,
          letterSpacing: 1.1,
        ),
      );

  static pw.Widget _pill(
    String text,
    PdfColor fill,
    PdfColor ink, {
    required double size,
  }) =>
      pw.Container(
        padding: pw.EdgeInsets.symmetric(
          horizontal: size * 0.8,
          vertical: size * 0.28,
        ),
        decoration: pw.BoxDecoration(
          color: fill,
          borderRadius: pw.BorderRadius.circular(size * 1.2),
        ),
        child: pw.Text(
          text,
          style: pw.TextStyle(
            fontSize: size,
            fontWeight: pw.FontWeight.bold,
            color: ink,
          ),
        ),
      );

  static PdfColor _pdf(Color color) => PdfColor.fromInt(color.toARGB32());

  // -- Formatting -------------------------------------------------------

  /// Longest free-text values the sheet prints in full. The forms that
  /// collect them set no limit, and an unbounded value is the one way the
  /// report could outgrow its single A4 page; anything longer is shortened
  /// with an ellipsis rather than pushing the disclaimer onto a second sheet.
  /// Far above any real name, breed, email or clinic name.
  @visibleForTesting
  static const maxNameChars = 60;
  @visibleForTesting
  static const maxBreedChars = 60;
  @visibleForTesting
  static const maxShortChars = 18;
  @visibleForTesting
  static const maxEmailChars = 48;
  @visibleForTesting
  static const maxVetChars = 72;

  /// [value] cut to [max] characters, ending in "..." when it was cut.
  @visibleForTesting
  static String clip(String value, int max) => _clip(value, max);

  static String _clip(String value, int max) {
    final runes = value.runes.toList();
    if (runes.length <= max) return value;
    return '${String.fromCharCodes(runes.take(max - 3)).trimRight()}...';
  }

  static String _orNotRecorded(String? value) =>
      (value == null || value.trim().isEmpty) ? 'Not recorded' : value.trim();

  static String _join(List<String?> values) => values
      .map((v) => v?.trim() ?? '')
      .where((v) => v.isNotEmpty)
      .join(' · ');

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  static String _longDate(DateTime date) =>
      '${date.day} ${_months[date.month - 1]} ${date.year}';

  static String _isoDate(DateTime date) =>
      '${date.year}-${_two(date.month)}-${_two(date.day)}';

  static String _two(int value) => value.toString().padLeft(2, '0');

  /// The report's categories in the order the document prints them.
  ///
  /// Questionnaire order, which is the same order the report screen renders
  /// — an owner pointing at a row on their phone and a vet reading the paper
  /// have to be looking at the same list. Reading the stored map directly
  /// gave that only by luck: Firestore does not guarantee field order, so a
  /// cloud-restored report could print in a different sequence than it
  /// displayed.
  @visibleForTesting
  static List<MapEntry<String, double>> categoriesForReport(
    ScoreResult result,
  ) =>
      orderedCategoryScores(result.categoryScores);

  /// When the assessment was completed, to the minute.
  @visibleForTesting
  static String assessedStamp(DateTime when) {
    final t = when.toLocal();
    return '${_longDate(t)} at ${_clock(t)}';
  }

  /// When the document was produced.
  @visibleForTesting
  static String generationStamp(DateTime when) {
    final t = when.toLocal();
    return '${_isoDate(t)} ${_clock(t)}';
  }

  static String _clock(DateTime t) {
    final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$hour:${_two(t.minute)} ${t.hour < 12 ? 'am' : 'pm'}';
  }
}
