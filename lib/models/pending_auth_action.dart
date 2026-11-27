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

  const PendingAuthAction._({
    required this.destination,
    this.addProductId,
    this.quantity = 1,
    this.saveReportIdentity,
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

  /// Whether signing in for this action carries the guest's on-device
  /// pet and reports into the account.
  ///
  /// Only Save report does. Every other reason to sign in — the cart,
  /// Orders, Account — starts the account clean, and the guest's device-only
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
      'save: $saveReportIdentity)';
}
