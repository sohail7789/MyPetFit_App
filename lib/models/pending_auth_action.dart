import 'pet_info.dart';
import 'score_result.dart';

/// Which way a guest asked for their report's PDF.
enum ReportExportKind {
  /// "Share report with your vet": the platform share sheet.
  share,

  /// "Print report": the platform print dialog, which on Android is also
  /// where Save as PDF lives.
  print,
}

/// The report a guest asked to export, captured when they tapped.
///
/// Carried with the action rather than looked up afterwards because it
/// cannot be: signing in for anything but Save report clears the guest's
/// on-device report (see [PendingAuthAction.keepsGuestData]). This copy is
/// only ever turned into a PDF on this device. It is never written to the
/// account, so exporting is not a back door to keeping guest data.
class PendingReportExport {
  final ReportExportKind kind;
  final ScoreResult result;
  final PetInfo? pet;
  final OwnerInfo? owner;

  const PendingReportExport({
    required this.kind,
    required this.result,
    this.pet,
    this.owner,
  });
}

/// What a guest was trying to do when they were asked to sign in.
///
/// Held in memory only, by [AuthProvider]. It is deliberately not persisted:
/// a destination that survived a restart could fire long after the moment it
/// belonged to, and a stale "add to cart" replayed into someone's account is
/// worse than asking them to tap Add again.
///
/// Carries everything needed to finish the action after sign-in — never a
/// product, a price or a user id. The product is looked up from the live
/// catalogue when the action runs, so nothing quoted here can go stale.
class PendingAuthAction {
  /// Where to land once the account is restored. Always an in-app path.
  final String destination;

  /// The product a guest tapped Add on, if that is what they were doing.
  final String? addProductId;

  /// How many of [addProductId] to put in the cart.
  final int quantity;

  /// The assessment a guest asked to save, by [QuizProvider.identityOf].
  final String? saveReportIdentity;

  /// The report PDF a guest asked to share or print.
  final PendingReportExport? reportExport;

  /// Whether a guest asked to share the app itself (not a report).
  final bool shareApp;

  const PendingAuthAction._({
    required this.destination,
    this.addProductId,
    this.quantity = 1,
    this.saveReportIdentity,
    this.reportExport,
    this.shareApp = false,
  });

  /// Return to [destination] and do nothing else — cart, orders, account.
  const PendingAuthAction.open(String destination)
    : this._(destination: destination);

  /// Return to [destination] and add [productId] to the cart.
  const PendingAuthAction.addToCart({
    required String destination,
    required String productId,
    int quantity = 1,
  }) : this._(
         destination: destination,
         addProductId: productId,
         quantity: quantity,
       );

  /// Return to [destination] and save the report [identity] to the account.
  const PendingAuthAction.saveReport({
    required String destination,
    required String identity,
  }) : this._(destination: destination, saveReportIdentity: identity);

  /// Return to [destination] and open [export]'s PDF once, on this device.
  const PendingAuthAction.exportReport({
    required String destination,
    required PendingReportExport export,
  }) : this._(destination: destination, reportExport: export);

  /// Return to [destination] and open the share sheet for the app.
  const PendingAuthAction.shareApp({required String destination})
    : this._(destination: destination, shareApp: true);

  /// Whether signing in for this action carries the guest's on-device
  /// pet and reports into the account.
  ///
  /// Only Save report does. Every other reason to sign in — the cart,
  /// Orders, Account, exporting the PDF, sharing the app — starts the account clean, and the guest's device-only
  /// data is cleared at sign-in. A null action (signing in with nothing
  /// pending) keeps nothing either.
  static bool keepsGuestData(PendingAuthAction? action) =>
      action?.saveReportIdentity != null;

  /// Whether [destination] is safe to hand to the router.
  ///
  /// The value only ever comes from app code today, but a path is checked
  /// before it is navigated to rather than trusted because of where it came
  /// from — the same rule the consent screen applies to its `next`.
  bool get hasSafeDestination =>
      destination.startsWith('/') && !destination.startsWith('//');

  @override
  String toString() =>
      'PendingAuthAction($destination, add: $addProductId x$quantity, '
      'save: $saveReportIdentity, export: ${reportExport?.kind}, shareApp: $shareApp)';
}
