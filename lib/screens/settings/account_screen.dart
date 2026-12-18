import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_links.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/push_notification_service.dart';
import '../../widgets/neon_dialog.dart';
import '../account/delete_account_screen.dart';
import '../info/rules_screen.dart';
import '../support/support_screen.dart';
import 'appearance_screen.dart';
import 'blocked_players_screen.dart';
import 'notification_settings_screen.dart';
import 'privacy_screen.dart';
import 'battle_card_screen.dart';

/// Account & settings, reached from the profile avatar in the Home header.
///
/// This is the ACCOUNT surface, deliberately distinct from the bottom
/// Profile tab, which is the player's PUBLIC profile (identity, form,
/// stats). Everything here is about managing the account: how it works,
/// notifications, appearance, and who you have blocked. Each entry reuses a
/// screen that already exists - this is a hub, not new machinery.
///
/// Sign out and Delete my account also live at the bottom of Profile; they
/// are repeated here (with Support, Terms and Privacy) in a compact footer
/// group because store reviewers and players look for them in Settings.
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final email = context.read<AuthService>().currentUser?.email;
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          if (email != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Text(email, style: Theme.of(context).textTheme.bodySmall),
            ),
          // "How it works" moved here from Home (developer's call, 2026-09-14):
          // it sits under the account, one level in, rather than taking a slot
          // on Home. Opens the rules + the interactive "how a battle works"
          // demo + support.
          _tile(
            context,
            icon: Icons.menu_book_outlined,
            label: 'How it works',
            onTap: () => _push(context, const RulesScreen()),
          ),
          _tile(
            context,
            icon: Icons.badge_outlined,
            label: 'Battle card',
            onTap: () => _push(context, const BattleCardScreen()),
          ),
          _tile(
            context,
            icon: Icons.notifications_outlined,
            label: 'Notifications',
            onTap: () => _push(context, const NotificationSettingsScreen()),
          ),
          _tile(
            context,
            icon: Icons.palette_outlined,
            label: 'Appearance',
            onTap: () => _push(context, const AppearanceScreen()),
          ),
          _tile(
            context,
            icon: Icons.lock_outline,
            label: 'Privacy',
            onTap: () => _push(context, const PrivacyScreen()),
          ),
          _tile(
            context,
            icon: Icons.block,
            label: 'Blocked players',
            onTap: () => _push(context, const BlockedPlayersScreen()),
          ),
          const Divider(height: 24),
          _smallTile(
            context,
            icon: Icons.support_agent,
            label: 'Support',
            onTap: () => _push(context, const SupportScreen()),
          ),
          _smallTile(
            context,
            icon: Icons.description_outlined,
            label: 'Terms of Service',
            external: true,
            onTap: () => openExternalUrl(kTermsUrl),
          ),
          _smallTile(
            context,
            icon: Icons.privacy_tip_outlined,
            label: 'Privacy Policy',
            external: true,
            onTap: () => openExternalUrl(kPrivacyUrl),
          ),
          _smallTile(
            context,
            icon: Icons.logout,
            label: 'Sign out',
            onTap: () => _confirmSignOut(context),
          ),
          _smallTile(
            context,
            icon: Icons.delete_outline,
            label: 'Delete account',
            color: const Color(0xFFE05252),
            onTap: () => _push(context, const DeleteAccountScreen()),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  void _push(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  /// Same as Profile's sign-out: drop this device's push token (best-effort),
  /// sign out, and clear the pushed routes so the welcome screen shows.
  Future<void> _confirmSignOut(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => NeonDialog(
        title: const Text('Sign out?'),
        content: const Text(
          'You can log back in with your email and password.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final push = context.read<PushNotificationService>();
    final auth = context.read<AuthService>();
    final nav = Navigator.of(context);
    try {
      await push.unregister();
    } catch (_) {
      // Best-effort - never trap someone in an account they're leaving.
    }
    await auth.signOut();
    nav.popUntil((r) => r.isFirst);
  }

  /// The compact footer rows (Support, legal, sign out, delete).
  Widget _smallTile(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool external = false,
    Color? color,
  }) {
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      leading: Icon(icon, size: 20, color: color),
      title: Text(label, style: color == null ? null : TextStyle(color: color)),
      trailing: Icon(
        external ? Icons.open_in_new : Icons.chevron_right,
        size: 18,
      ),
      onTap: onTap,
    );
  }

  Widget _tile(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon),
      title: Text(label),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}
