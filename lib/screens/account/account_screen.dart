import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../config/app_version.dart';
import '../../config/assets.dart';
import '../../config/routes.dart';
import '../../config/theme.dart';
import '../../models/pending_auth_action.dart';
import '../../providers/address_provider.dart';
import '../../providers/app_startup_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/cart_provider.dart';
import '../../providers/theme_provider.dart';
import '../../providers/pet_info_provider.dart';
import '../../providers/quiz_provider.dart';
import '../../providers/reminders_provider.dart';
import '../../services/app_sharer.dart';
import '../../services/crash_reporter.dart';
import '../../services/reminder_scheduler.dart';
import '../../widgets/app_button.dart';
import '../../widgets/design_image.dart';
import '../../widgets/settings_tile.dart';
import '../../widgets/sign_in_prompt.dart';

/// Screen 31 — Account.
///
/// Open to guests. Theme, language, reminders, the notifications inbox and
/// the legal pages are device settings or public pages and work without an
/// account. The rows that hold account data (profile, pets, orders,
/// addresses, account deletion) ask a guest to sign in when tapped.
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  /// Opens the share sheet for an account; asks a guest to sign in first,
  /// and the sheet then opens by itself once they have.
  static void _shareApp(BuildContext context) {
    if (!requireAccount(
      context,
      const PendingAuthAction.shareApp(destination: AppRoutes.account),
      title: 'Sign in to share MyPetFit',
    )) {
      return;
    }
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    AppSharer.share(origin: origin).catchError((Object error, StackTrace st) {
      CrashReporter.report(error, st);
      return false;
    });
  }

  /// Opens [route], asking a guest to sign in first.
  ///
  /// After sign-in the guest lands on [route], through the same pending
  /// action every other gated button uses.
  static void _openAccountRow(
    BuildContext context,
    String route,
    String title,
  ) {
    if (requireAccount(context, PendingAuthAction.open(route), title: title)) {
      context.push(route);
    }
  }

  Future<void> _logOut(BuildContext context) async {
    // Resolved before the first await so nothing reaches for a stale context.
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final quiz = context.read<QuizProvider>();
    final cart = context.read<CartProvider>();
    final address = context.read<AddressProvider>();
    final pets = context.read<PetInfoProvider>();
    final auth = context.read<AuthProvider>();
    final startup = context.read<AppStartupProvider>();
    final reminders = context.read<RemindersProvider>();
    final reminderScheduler = context.read<ReminderScheduler>();

    // Pending reminders name the pet they are about ("Time to check in on
    // Bruno"), so leaving them registered would pop that pet's name onto the
    // next person's lock screen weeks after they signed in. Cancelled with
    // the OS *and* the preference cleared, for the same reason the address
    // below is: this is per-user state on a shared device.
    await reminderScheduler.cancelAll();
    await reminders.reset();

    await quiz.resetAll();
    await cart.reset();
    await pets.reset();
    // The delivery address is per-user; leaving it behind would hand the
    // next person to sign in on this device someone else's home address.
    await address.reset();
    // initialize() refuses to run again once it has reported ready, so
    // without this the next person to sign in on this device inherits
    // that verdict and none of their own data is ever fetched.
    startup.reset();

    try {
      await auth.signOut();
    } catch (error, stack) {
      // The session did not end. Staying put and saying so is the honest
      // outcome — sending someone to the sign-in screen while their Firebase
      // session is still live is exactly the state this fix exists to
      // prevent.
      //
      // The exception itself goes to diagnostics, not to the user: a failed
      // sign-out is a platform or Firebase error whose text can name project
      // internals and tells nobody what to do next.
      CrashReporter.report(error, stack);
      messenger.showSnackBar(
        const SnackBar(
          content: Text("Couldn't sign out. Please try again."),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    router.go(AppRoutes.signIn);
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final pets = context.watch<PetInfoProvider>();
    final petCount = pets.petCount;
    final guest = isGuest(context);

    return Scaffold(
      backgroundColor: context.c.surface,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Text('Account', style: context.t.h2),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
                children: [
                  _ProfileCard(
                    name: guest
                        ? 'Guest'
                        : auth.displayName.trim().isEmpty
                        ? 'Your profile'
                        : auth.displayName,
                    subtitle: guest
                        ? 'Browsing without an account'
                        : [
                            if (auth.email.isNotEmpty) auth.email,
                            '$petCount ${petCount == 1 ? 'pet' : 'pets'}',
                          ].join(' · '),
                    // The design's profile card carries an "Edit" link; it
                    // belongs on the owner profile, not My pets.
                    onEdit: () => _openAccountRow(
                      context,
                      AppRoutes.ownerProfile,
                      'Sign in to view your profile',
                    ),
                  ),
                  const SizedBox(height: 14),
                  SettingsGroup(
                    children: [
                      SettingsTile(
                        icon: Icons.person_outline_rounded,
                        label: 'Owner profile',
                        onTap: () => _openAccountRow(
                          context,
                          AppRoutes.ownerProfile,
                          'Sign in to view your profile',
                        ),
                      ),
                      SettingsTile(
                        icon: Icons.pets_rounded,
                        label: 'My pets',
                        onTap: () => _openAccountRow(
                          context,
                          AppRoutes.pets,
                          'Sign in to manage your pets',
                        ),
                      ),
                      SettingsTile(
                        icon: Icons.inventory_2_outlined,
                        label: 'Orders',
                        onTap: () => _openAccountRow(
                          context,
                          AppRoutes.orders,
                          'Sign in to see your orders',
                        ),
                      ),
                      SettingsTile(
                        icon: Icons.location_on_outlined,
                        label: 'Delivery address',
                        onTap: () => _openAccountRow(
                          context,
                          AppRoutes.addresses,
                          'Sign in to manage your addresses',
                        ),
                      ),
                      SettingsTile(
                        icon: Icons.notifications_none_rounded,
                        label: 'Reminders & notifications',
                        onTap: () => context.push(AppRoutes.reminders),
                      ),
                      // The row names the destination, not the current value.
                      // Appending the selection made this the only row in the
                      // group whose width depended on its data — a longer
                      // language name pushed the label toward the chevron —
                      // and the selection is shown on the screen the row
                      // opens. The preference itself is untouched; only this
                      // label stopped repeating it.
                      SettingsTile(
                        icon: Icons.language_rounded,
                        label: 'Language',
                        onTap: () => context.push(AppRoutes.language),
                      ),
                      // Inline rather than its own screen, and three-way
                      // rather than a switch: "follow the device" is a real
                      // choice here, not the absence of one, and a toggle
                      // cannot express it without being a trapdoor.
                      SettingsSegmentedTile<ThemeMode>(
                        icon: Icons.contrast_rounded,
                        label: 'Theme',
                        options: const [
                          (ThemeMode.light, 'Light'),
                          (ThemeMode.system, 'System'),
                          (ThemeMode.dark, 'Dark'),
                        ],
                        value: context.watch<ThemeProvider>().mode,
                        onChanged: (mode) =>
                            context.read<ThemeProvider>().select(mode),
                      ),
                      // Shares the app's store link. Not the report PDF,
                      // which is shared from the report itself.
                      SettingsTile(
                        icon: Icons.ios_share_rounded,
                        label: 'Share MyPetFit',
                        onTap: () => _shareApp(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(4, 2, 4, 0),
                    child: SectionLabelText('Legal & data'),
                  ),
                  const SizedBox(height: 10),
                  SettingsGroup(
                    children: [
                      SettingsTile(
                        icon: Icons.article_outlined,
                        label: 'Terms of Service',
                        onTap: () => context.push(AppRoutes.terms),
                      ),
                      SettingsTile(
                        icon: Icons.shield_outlined,
                        label: 'Privacy Policy',
                        onTap: () => context.push(AppRoutes.privacy),
                      ),
                      SettingsTile(
                        icon: Icons.delete_outline_rounded,
                        label: 'Delete account',
                        destructive: true,
                        onTap: () => _openAccountRow(
                          context,
                          AppRoutes.deleteAccount,
                          'Sign in to manage your account',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  // A guest has no session to end. They get the way in
                  // instead, through the same prompt as every gated action,
                  // so its guest-report warning still applies.
                  if (guest)
                    AppButton(
                      label: 'Log in or sign up',
                      variant: AppButtonVariant.outline,
                      height: 52,
                      onPressed: () => showSignInPrompt(
                        context,
                        action: const PendingAuthAction.open(AppRoutes.account),
                        title: 'Sign in to MyPetFit',
                      ),
                    )
                  else
                    AppButton(
                      label: 'Log out',
                      variant: AppButtonVariant.outline,
                      height: 52,
                      onPressed: () => _logOut(context),
                    ),
                  const SizedBox(height: 14),
                  FutureBuilder<String?>(
                    future: AppVersion.load(),
                    builder: (context, snapshot) => Text(
                      appVersionLabel(snapshot.data),
                      textAlign: TextAlign.center,
                      style: AppTheme.font(
                        size: 12,
                        color: context.c.placeholder,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Uppercase group label ("LEGAL & DATA").
class SectionLabelText extends StatelessWidget {
  final String text;

  const SectionLabelText(this.text, {super.key});

  @override
  Widget build(BuildContext context) =>
      Text(text.toUpperCase(), style: context.t.overline);
}

class _ProfileCard extends StatelessWidget {
  final String name;
  final String subtitle;
  final VoidCallback onEdit;

  const _ProfileCard({
    required this.name,
    required this.subtitle,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: context.c.surfaceLow,
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        border: Border.all(color: context.c.border),
      ),
      child: Row(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: context.c.surfaceRaised,
              shape: BoxShape.circle,
            ),
            clipBehavior: Clip.antiAlias,
            padding: const EdgeInsets.all(5),
            child: const DesignImage(AppAssets.emoHappy),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.font(
                    size: 16,
                    weight: FontWeight.w800,
                    color: context.c.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.font(size: 13, color: context.c.body),
                ),
              ],
            ),
          ),
          // The word alone was a ~40×18 dp target; the box around it gives
          // the 48 dp minimum without changing how the card looks.
          Semantics(
            button: true,
            child: GestureDetector(
              onTap: onEdit,
              behavior: HitTestBehavior.opaque,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Align(
                    alignment: Alignment.centerRight,
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      'Edit',
                      style: AppTheme.font(
                        size: 13,
                        weight: FontWeight.w700,
                        color: context.c.actionText,
                      ),
                    ),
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

/// The footer line under the Account screen. Without a version it reads
/// cleanly rather than showing a guessed one.
String appVersionLabel(String? version) => version == null
    ? 'MyPetFit · Made with care for pets'
    : 'MyPetFit v$version · Made with care for pets';
