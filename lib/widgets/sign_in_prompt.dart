import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../config/assets.dart';
import '../config/routes.dart';
import '../config/theme.dart';
import '../models/pending_auth_action.dart';
import '../providers/auth_provider.dart';
import '../providers/quiz_provider.dart';
import 'app_button.dart';
import 'design_image.dart';

/// The wording the client asked for. Used for every cart action — Add, the
/// cart icon and checkout — so the same request always reads the same way.
const kSignInPromptCartTitle = 'Sign in to add items to your cart';

/// What the guest chose in the prompt.
enum SignInPromptChoice { logIn, signUp, notNow }

/// Lets the action through for an account; asks a guest to sign in first.
///
/// Returns true when the caller may go ahead, which is only ever for a
/// signed-in user. For anyone else the prompt is shown, [action] is
/// remembered if they choose to sign in, and false is returned — the caller
/// does nothing, and the action is finished after sign-in by the app's
/// pending-action runner instead.
bool requireAccount(
  BuildContext context,
  PendingAuthAction action, {
  String title = kSignInPromptCartTitle,
  String? message,
}) {
  if (!isGuest(context, listen: false)) return true;
  showSignInPrompt(context, action: action, title: title, message: message);
  return false;
}

/// Whether the app is being browsed as a guest.
///
/// Keyed on the explicit guest flag, not on "not signed in": a screen only
/// changes for someone who chose to browse without an account. Signed-out
/// users never reach these screens — the router sends them to sign-in — so
/// this keeps every existing path exactly as it was.
///
/// Tolerates a tree with no [AuthProvider], so a screen pumped on its own
/// renders as it always has.
bool isGuest(BuildContext context, {bool listen = true}) {
  try {
    return Provider.of<AuthProvider>(context, listen: listen).isGuest;
  } on ProviderNotFoundException {
    return false;
  }
}

/// Whether a prompt is already on screen. A double tap on Add, or a rebuild
/// that re-runs a handler, must not stack a second sheet over the first.
bool _promptOpen = false;

/// Shows the sign-in prompt and acts on the choice.
///
/// One component for every gated action, so the guest sees the same sheet
/// whether they tapped Add, the cart, Orders or Account. Log in and Sign up
/// are *pushed* over the current screen, so backing out of either returns
/// the guest exactly where they were; Not now closes the sheet and nothing
/// else.
Future<SignInPromptChoice?> showSignInPrompt(
  BuildContext context, {
  required PendingAuthAction action,
  String title = kSignInPromptCartTitle,
  String? message,
}) async {
  if (_promptOpen) return null;
  _promptOpen = true;

  final auth = context.read<AuthProvider>();
  final router = GoRouter.of(context);

  // Signing in for anything but Save report clears the guest's on-device
  // report (see [PendingAuthAction.keepsGuestData]). Said up front, so it
  // is never a surprise.
  final warnReportLost =
      !PendingAuthAction.keepsGuestData(action) && _guestHasReport(context);
  // Exporting still delivers the PDF, so the notice says so rather than
  // reading as though the report were simply lost.
  final notice = action.reportExport != null
      ? kGuestReportExportNotice
      : kGuestReportNotKeptNotice;

  SignInPromptChoice? choice;
  try {
    choice = await showModalBottomSheet<SignInPromptChoice>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      // Over the whole app, tab bar included: opened from a tab's own
      // navigator the sheet sat behind the bottom navigation.
      useRootNavigator: true,
      builder: (_) => _PromptLifetime(
        child: SignInPromptSheet(
          title: title,
          message: message,
          warnReportLost: warnReportLost,
          notice: notice,
        ),
      ),
    );
  } finally {
    _promptOpen = false;
  }

  switch (choice) {
    case SignInPromptChoice.logIn:
      auth.requestSignIn(action);
      router.push(AppRoutes.signIn);
    case SignInPromptChoice.signUp:
      auth.requestSignIn(action);
      router.push(AppRoutes.signUp);
    case SignInPromptChoice.notNow:
    case null:
      // Dismissed by dragging or tapping outside counts as Not now.
      auth.clearPendingAction();
  }
  return choice;
}

/// Whether this guest has an assessment result stored on the device.
bool _guestHasReport(BuildContext context) {
  try {
    return context.read<QuizProvider>().assessmentHistory.isNotEmpty;
  } on ProviderNotFoundException {
    return false;
  }
}

/// The line shown when signing in now would clear a guest's report.
const kGuestReportNotKeptNotice =
    'Your guest assessment isn’t kept when you sign in from here. To keep '
    'it, open your report and tap Save report first.';

/// The line shown when a guest exports a report they have not saved: the
/// PDF still opens after sign-in, but the assessment is not kept.
const kGuestReportExportNotice =
    'Your PDF opens as soon as you sign in. The assessment itself isn’t '
    'kept in your account — to keep it, tap Save report first.';

/// Holds [_promptOpen] for exactly as long as the sheet exists.
///
/// The `finally` in [showSignInPrompt] only runs if the sheet's future
/// completes, and a sheet removed by navigation rather than popped never
/// completes it — which would leave the flag set and every later prompt
/// silently refused. Disposal always happens.
class _PromptLifetime extends StatefulWidget {
  final Widget child;

  const _PromptLifetime({required this.child});

  @override
  State<_PromptLifetime> createState() => _PromptLifetimeState();
}

class _PromptLifetimeState extends State<_PromptLifetime> {
  @override
  void dispose() {
    _promptOpen = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Clears a guest's pending action when they back out of signing in.
///
/// Backing out is a cancel: whatever they were about to do should not fire
/// later when they sign in for some other reason. Wraps both Sign in and
/// Create Account.
class GuestBackOut extends StatelessWidget {
  final Widget child;

  const GuestBackOut({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) return;
        final auth = context.read<AuthProvider>();
        if (!auth.isSignedIn) auth.clearPendingAction();
      },
      child: child,
    );
  }
}

/// The sheet itself, separate from [showSignInPrompt] so it can be pumped
/// on its own in a test.
class SignInPromptSheet extends StatelessWidget {
  final String title;
  final String? message;

  /// Shows [notice] above the buttons.
  final bool warnReportLost;

  /// What the warning says when [warnReportLost] is set.
  final String notice;

  const SignInPromptSheet({
    super.key,
    this.title = kSignInPromptCartTitle,
    this.message,
    this.warnReportLost = false,
    this.notice = kGuestReportNotKeptNotice,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          color: context.c.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        ),
        padding: const EdgeInsets.fromLTRB(22, 10, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: context.c.dotInactive,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const Center(
              child: DesignImage(
                AppAssets.emoHappy,
                width: 88,
                semanticLabel: 'Happy puppy',
              ),
            ),
            const SizedBox(height: 12),
            Text(title, textAlign: TextAlign.center, style: context.t.h3),
            const SizedBox(height: 6),
            Text(
              message ??
                  'Create a free account or log in to keep your cart, '
                      'orders and reports in one place.',
              textAlign: TextAlign.center,
              style: AppTheme.font(
                size: 13.5,
                color: context.c.body,
                height: 1.5,
              ),
            ),
            if (warnReportLost) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                decoration: BoxDecoration(
                  color: context.c.tintPanel,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  notice,
                  textAlign: TextAlign.center,
                  style: AppTheme.font(
                    size: 12.5,
                    weight: FontWeight.w600,
                    color: context.c.bodyStrong,
                    height: 1.45,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            AppButton(
              label: 'Log in',
              height: AppTheme.ctaHeightCompact,
              onPressed: () =>
                  Navigator.of(context).pop(SignInPromptChoice.logIn),
            ),
            const SizedBox(height: 10),
            AppButton(
              label: 'Sign up',
              variant: AppButtonVariant.outline,
              height: 52,
              onPressed: () =>
                  Navigator.of(context).pop(SignInPromptChoice.signUp),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () =>
                  Navigator.of(context).pop(SignInPromptChoice.notNow),
              child: Text(
                'Not now',
                style: AppTheme.font(
                  size: 14.5,
                  weight: FontWeight.w700,
                  color: context.c.muted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
