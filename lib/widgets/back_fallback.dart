import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../config/routes.dart';

/// Makes the system Back button (and the Android back gesture) do what the
/// screen's own back arrow does.
///
/// The assessment flow moves on with `go` in places — consent hands over to
/// the pet form, Retake restarts the questionnaire — which replaces the
/// stack. The on-screen arrows already cope with that through
/// [AppNavigation.backOr], but system Back had nothing to pop and closed the
/// app from the middle of the flow, discarding a half-filled form.
///
/// When there is a page underneath, Back pops as usual. When there is not,
/// it lands on [fallback] instead of leaving the app. [onBack], when given,
/// is consulted first and handles Back itself by returning true — the
/// questionnaire uses it to step to the previous category, as its header
/// arrow does.
class BackFallback extends StatelessWidget {
  final String fallback;
  final bool Function()? onBack;
  final Widget child;

  const BackFallback({
    super.key,
    required this.fallback,
    this.onBack,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    // Outside a GoRouter (a screen pumped on its own in a test) there is no
    // fallback to go to, so Back behaves as it always did.
    if (router == null) return child;

    return PopScope(
      canPop: onBack == null && router.canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (onBack?.call() ?? false) return;
        context.backOr(fallback);
      },
      child: child,
    );
  }
}
