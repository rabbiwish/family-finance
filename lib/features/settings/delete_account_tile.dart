import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../auth/auth_repository.dart';

/// Public page that explains account and data deletion (Play Store link).
const String kDeleteAccountPageUrl =
    'https://rabbiwish.github.io/family-finance/delete-account.html';

/// Settings button: "delete my account" (Google Play requirement). Records a
/// deletion request on the server (`request_account_deletion`), then signs
/// out. The owner completes the deletion; nothing is erased automatically.
class DeleteAccountButton extends ConsumerStatefulWidget {
  const DeleteAccountButton({super.key});

  @override
  ConsumerState<DeleteAccountButton> createState() => _DeleteAccountButtonState();
}

class _DeleteAccountButtonState extends ConsumerState<DeleteAccountButton> {
  bool _busy = false;

  Future<void> _start(bool bn) async {
    final TextEditingController reason = TextEditingController();
    final TextEditingController confirm = TextEditingController();
    final String word = bn ? 'মুছুন' : 'DELETE';
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setLocal) => AlertDialog(
          title: Text(bn ? 'অ্যাকাউন্ট মুছে ফেলার অনুরোধ' : 'Request account deletion'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  bn
                      ? 'অনুরোধ পাঠালে আপনি লগআউট হবেন আর এই ফোনে নোটিফিকেশন বন্ধ হবে। '
                          '৩০ দিনের মধ্যে আপনার লগইন অ্যাকাউন্ট ও ব্যক্তিগত তথ্য মুছে ফেলা হবে।\n\n'
                          'আপনি পরিবার-প্রধান হলে এবং পরিবারে আর কেউ না থাকলে পুরো পরিবারের হিসাবও মুছে যাবে। '
                          'অন্য সদস্য থাকলে আগে প্রধানের দায়িত্ব কাউকে দিন। '
                          'সদস্য হলে পরিবারের খাতায় আপনার লেখা লেনদেন থেকে যাবে, কারণ সেটা পুরো পরিবারের হিসাব।'
                      : 'You will be signed out and notifications on this phone stop. '
                          'Your login account and personal data are deleted within 30 days.\n\n'
                          'If you are the family head and the only member, the whole family ledger is deleted too. '
                          'If others are in the family, hand over the head role first. '
                          'A member\'s entries stay in the family ledger, because it belongs to the whole family.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('delete_account_reason'),
                  controller: reason,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: bn ? 'কারণ (ইচ্ছা হলে)' : 'Reason (optional)',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('delete_account_confirm'),
                  controller: confirm,
                  onChanged: (_) => setLocal(() {}),
                  decoration: InputDecoration(
                    labelText: bn ? 'নিশ্চিত করতে লিখুন: $word' : 'Type $word to confirm',
                  ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(bn ? 'বাতিল' : 'Cancel'),
            ),
            FilledButton(
              key: const Key('delete_account_submit'),
              style: FilledButton.styleFrom(backgroundColor: AppColors.expenseFill),
              onPressed: confirm.text.trim() == word
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: Text(bn ? 'অনুরোধ পাঠান' : 'Send request'),
            ),
          ],
        ),
      ),
    );
    final String why = reason.text;
    reason.dispose();
    confirm.dispose();
    if (ok != true || !mounted) {
      return;
    }
    final SupabaseClient? client = ref.read(supabaseClientProvider);
    if (client == null) {
      return;
    }
    setState(() => _busy = true);
    try {
      await client.rpc(
        'request_account_deletion',
        params: <String, dynamic>{'p_reason': why},
      );
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            bn
                ? 'অনুরোধ পাঠানো হয়েছে। ৩০ দিনের মধ্যে অ্যাকাউন্ট মুছে ফেলা হবে।'
                : 'Request sent. The account will be deleted within 30 days.',
          ),
        ),
      );
      await ref.read(authRepositoryProvider).signOut();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(bn ? 'পাঠানো যায়নি: $e' : 'Could not send: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool bn = ref.watch(appLocaleProvider) == AppLocale.bn;
    return TextButton.icon(
      key: const Key('settings_delete_account_button'),
      onPressed: _busy ? null : () => _start(bn),
      style: TextButton.styleFrom(foregroundColor: AppColors.expenseRed),
      icon: const Icon(Icons.person_remove_outlined, size: 18),
      label: Text(bn ? 'অ্যাকাউন্ট মুছে ফেলুন' : 'Delete my account'),
    );
  }
}
