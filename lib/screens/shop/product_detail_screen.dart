import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../config/assets.dart';
import '../../config/routes.dart';
import '../../config/theme.dart';
import '../../models/pending_auth_action.dart';
import '../../models/product.dart';
import '../../models/product_palette.dart';
import '../../providers/cart_provider.dart';
import '../../providers/product_provider.dart';
import '../../widgets/app_button.dart';
import '../../widgets/design_image.dart';
import '../../widgets/sign_in_prompt.dart';
import 'widgets/product_tile.dart';

/// Screen 25 — product detail.
class ProductDetailScreen extends StatelessWidget {
  final String productId;

  const ProductDetailScreen({super.key, required this.productId});

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<ProductProvider>();
    final product =
        catalog.products.where((p) => p.id == productId).firstOrNull;

    if (product == null) {
      return Scaffold(
        backgroundColor: context.c.surface,
        appBar: AppBar(leading: const BackButton()),
        body: Center(
          // Deep-linking here before the catalog lands is a load, not a 404.
          child: catalog.loading
              ? CircularProgressIndicator(
                  strokeWidth: 2.5,
                  valueColor:
                      AlwaysStoppedAnimation<Color>(context.c.action),
                )
              : catalog.error != null
              // The catalogue failed to load, so "not found" would be a
              // guess; offer the same retry the shop does.
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      "Couldn't load this product",
                      style: context.t.bodyText,
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () =>
                          context.read<ProductProvider>().loadProducts(),
                      child: const Text('Try again'),
                    ),
                  ],
                )
              : Text('Product not found', style: context.t.bodyText),
        ),
      );
    }

    final cart = context.watch<CartProvider>();
    final palette = ProductPalette.of(context, product.category);
    final quantity = cart.quantityOf(product.id);

    return Scaffold(
      backgroundColor: context.c.surface,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Hero(product: product, palette: palette),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(26, 18, 26, 12),
              children: [
                Text(
                  product.name,
                  style: AppTheme.font(
                    size: 23,
                    weight: FontWeight.w800,
                    color: context.c.ink,
                    letterSpacing: -0.7,
                    height: 1.2,
                  ),
                ),
                // Brand and pack size — the two things a shopper checks
                // before price, and both were sitting unused in the catalog.
                if (_subtitle(product) != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    _subtitle(product)!,
                    style: AppTheme.font(size: 13, color: context.c.muted),
                  ),
                ],
                const SizedBox(height: 10),
                _PriceRow(product: product),
                if (!product.inStock || product.isLowStock) ...[
                  const SizedBox(height: 10),
                  _StockNote(product: product),
                ],
                // "Why it's in the picks" — Firestore's `purpose`, with the
                // description standing in for products that lack one.
                const SizedBox(height: 14),
                _WhyCard(
                  text: product.purpose.trim().isNotEmpty
                      ? product.purpose
                      : product.description,
                ),
                // The long description. Skipped when `purpose` is absent,
                // because the card above is already showing it.
                if (product.purpose.trim().isNotEmpty &&
                    product.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text('About this product', style: context.t.cardTitle),
                  const SizedBox(height: 8),
                  Text(product.description, style: context.t.bodyText),
                ],
                if (product.keyBenefits.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text(
                    'What it does',
                    style: context.t.cardTitle,
                  ),
                  const SizedBox(height: 10),
                  for (final benefit in product.keyBenefits)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: _Bullet(text: benefit),
                    ),
                ],
                if (product.idealUsage.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text('Ideal use', style: context.t.cardTitle),
                  const SizedBox(height: 10),
                  for (final use in product.idealUsage)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: _Bullet(text: use),
                    ),
                ],
                if (product.targetPets.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text('Suitable for', style: context.t.cardTitle),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final pet in product.targetPets) _Chip(label: pet),
                    ],
                  ),
                ],
                // Unrated products arrive as 0 rather than null now, so the
                // row hides on that instead of showing an empty five stars.
                if (product.rating > 0) ...[
                  const SizedBox(height: 16),
                  _Rating(
                    rating: product.rating,
                    reviewCount: product.reviewCount,
                  ),
                ],
                if (product.subscriptionAvailable) ...[
                  const SizedBox(height: 14),
                  _Note(
                    icon: Icons.autorenew_rounded,
                    text: 'Available on subscription — set it up at checkout '
                        'once repeat orders are switched on.',
                  ),
                ],
                if (product.sku.trim().isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text(
                    'SKU ${product.sku}',
                    style: AppTheme.font(size: 11.5, color: context.c.faint),
                  ),
                ],
              ],
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: context.c.surface,
              border: Border(top: BorderSide(color: context.c.borderSoft)),
            ),
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 26),
            // Once it's in the cart the bar becomes a stepper plus a way
            // through to the cart, so the quantity can be corrected here
            // rather than only on the cart screen.
            child: quantity == 0
                ? AppButton(
                    label: 'Add to cart · ${formatPrice(product.price)}',
                    height: AppTheme.ctaHeightCompact,
                    // A guest is asked to sign in, then brought back here
                    // with this product added — see [requireAccount].
                    onPressed: () {
                      if (!requireAccount(
                        context,
                        PendingAuthAction.addToCart(
                          destination:
                              '${AppRoutes.productDetail}/${product.id}',
                          productId: product.id,
                        ),
                      )) {
                        return;
                      }
                      cart.setQuantity(product, 1);
                    },
                  )
                : Row(
                    children: [
                      SizedBox(
                        width: 132,
                        child: QuantityControl(
                          quantity: quantity,
                          barHeight: AppTheme.ctaHeightCompact,
                          onChanged: (q) => cart.setQuantity(product, q),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: AppButton(
                          label: 'View cart',
                          variant: AppButtonVariant.tinted,
                          height: AppTheme.ctaHeightCompact,
                          onPressed: () => context.push(AppRoutes.cart),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  final Product product;
  final ProductPalette palette;

  const _Hero({required this.product, required this.palette});

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;

    return SizedBox(
      height: 230 + topInset,
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: palette.gradient(context, start: 0, end: 0.7),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(60, 24, 60, 20),
                child: ProductArt(product: product, pawSize: 86),
              ),
            ),
          ),
          Positioned(
            top: topInset + 12,
            left: 22,
            child: CircleIconButton(
              icon: Icons.arrow_back_ios_new_rounded,
              size: 42,
              floating: true,
              semanticLabel: 'Back',
              onPressed: () => context.backOr(AppRoutes.shop),
            ),
          ),
          // Catalog `productType` values run long ("Soft Chews / Powder /
          // Tablets"), so the chip is bounded and ellipsised rather than
          // being allowed to run off the artwork.
          Positioned(
            bottom: 14,
            left: 24,
            right: 24,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: context.c.onAccent.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  product.displayTag.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.font(
                    size: 11,
                    weight: FontWeight.w800,
                    color: palette.accent,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WhyCard extends StatelessWidget {
  final String text;

  const _WhyCard({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
      decoration: BoxDecoration(
        color: context.c.tintPanel,
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        border: Border.all(color: context.c.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const DesignImage(AppAssets.emoTilt, width: 34, height: 34),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  // A guest has no picks — the product is not here because
                  // of any report of theirs.
                  isGuest(context) ? 'WHAT IT’S FOR' : 'WHY IT’S IN THE PICKS',
                  style: AppTheme.font(
                    size: 12,
                    weight: FontWeight.w800,
                    color: context.c.startText,
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(height: 3),
                Text(text, style: context.t.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  final String text;

  const _Bullet({required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: 2, right: 10),
          child: Icon(Icons.check_rounded, size: 15, color: context.c.successText),
        ),
        Expanded(child: Text(text, style: context.t.bodySmall)),
      ],
    );
  }
}


/// Brand and pack size, joined only where both exist.
String? _subtitle(Product product) {
  final parts = [product.brand.trim(), product.weight.trim()]
      .where((p) => p.isNotEmpty)
      .toList();
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Price, with the struck-through MRP and savings badge when discounted.
class _PriceRow extends StatelessWidget {
  final Product product;

  const _PriceRow({required this.product});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 6,
      children: [
        Text(
          formatPrice(product.price),
          style: AppTheme.font(
            size: 22,
            weight: FontWeight.w800,
            color: context.c.actionText,
          ),
        ),
        if (product.hasDiscount) ...[
          Text(
            formatPrice(product.mrp),
            style: AppTheme.font(
              size: 14.5,
              weight: FontWeight.w600,
              color: context.c.muted,
            ).copyWith(decoration: TextDecoration.lineThrough),
          ),
          if (product.savingsPercent > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: context.c.bandGoodTint,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                '${product.savingsPercent}% off',
                style: AppTheme.font(
                  size: 11.5,
                  weight: FontWeight.w800,
                  color: context.c.successText,
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// Out-of-stock and running-low warnings.
class _StockNote extends StatelessWidget {
  final Product product;

  const _StockNote({required this.product});

  @override
  Widget build(BuildContext context) {
    final out = !product.inStock;
    return _Note(
      icon: out ? Icons.remove_shopping_cart_outlined : Icons.timelapse_rounded,
      text: out
          ? 'Out of stock right now.'
          : 'Only ${product.stock} left in stock.',
      tone: out ? context.c.dangerText : context.c.warningText,
    );
  }
}

/// A single tinted line of supporting information.
class _Note extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color? tone;

  const _Note({required this.icon, required this.text, this.tone});

  @override
  Widget build(BuildContext context) {
    final colour = tone ?? context.c.actionText;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: colour),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: AppTheme.font(size: 12.5, color: colour, height: 1.45),
          ),
        ),
      ],
    );
  }
}

/// Pill used for the "Made for" list.
class _Chip extends StatelessWidget {
  final String label;

  const _Chip({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: context.c.tint,
        borderRadius: BorderRadius.circular(AppTheme.radiusChip),
      ),
      child: Text(
        label,
        style: AppTheme.font(
          size: 12.5,
          weight: FontWeight.w700,
          color: context.c.onTint,
        ),
      ),
    );
  }
}

class _Rating extends StatelessWidget {
  final double rating;
  final int reviewCount;

  const _Rating({required this.rating, this.reviewCount = 0});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        border: Border.all(color: context.c.border),
      ),
      child: Row(
        children: [
          for (var i = 0; i < 5; i++)
            Icon(
              Icons.star_rounded,
              size: 14,
              color: i < rating.round() ? context.c.star : context.c.dotInactive,
            ),
          const SizedBox(width: 8),
          Text(
            rating.toStringAsFixed(1),
            style: AppTheme.font(
              size: 13,
              weight: FontWeight.w700,
              color: context.c.ink,
            ),
          ),
          // The design carries a review count beside the score; hidden until
          // a product actually has reviews rather than showing "· 0".
          if (reviewCount > 0) ...[
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                '· $reviewCount pet parents',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.font(size: 12.5, color: context.c.muted),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
