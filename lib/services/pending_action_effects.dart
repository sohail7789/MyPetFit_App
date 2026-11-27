import '../models/pending_auth_action.dart';
import '../models/product.dart';
import '../providers/cart_provider.dart';

/// The cart half of finishing a [PendingAuthAction].
///
/// Split out of the app shell so the one rule that matters — a single tap
/// on Add puts the product in the cart once, however many times sign-in
/// notifies — can be pinned down without standing up Firebase and a router.
///
/// Returns a line to show the user, or null when there is nothing to say.
String? completePendingAdd(
  PendingAuthAction action,
  CartProvider cart,
  List<Product> catalog,
) {
  final productId = action.addProductId;
  if (productId == null) return null;

  final product = catalog.where((p) => p.id == productId).firstOrNull;
  if (product == null) {
    // Looked up live rather than carried in the action, so a product
    // withdrawn while the guest was signing in is not added from a stale
    // copy. Saying so beats silently doing nothing.
    return "Couldn't add that item — please tap Add again.";
  }

  // Only into an empty slot. If it is already there the add has happened,
  // and doing it again is how one tap becomes two.
  if (cart.quantityOf(productId) > 0) return null;

  cart.setQuantity(product, action.quantity);
  return 'Added ${product.name} to your cart';
}
