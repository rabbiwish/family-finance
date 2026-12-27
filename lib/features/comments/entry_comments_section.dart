import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../investments/investment_sheets.dart' show tr;
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';
import 'entry_comments_repository.dart';

/// Comments under a transaction, with a box to write one. The other family
/// members get a notification from the server.
class EntryCommentsSection extends ConsumerStatefulWidget {
  const EntryCommentsSection({
    super.key,
    required this.entryId,
    this.canWrite = true,
  });

  final String entryId;
  final bool canWrite;

  @override
  ConsumerState<EntryCommentsSection> createState() =>
      _EntryCommentsSectionState();
}

class _EntryCommentsSectionState extends ConsumerState<EntryCommentsSection> {
  static const Uuid _uuid = Uuid();
  final TextEditingController _text = TextEditingController();

  /// Kept until the comment is saved, so sending again never posts it twice.
  String _commentId = _uuid.v4();
  String? _sentText;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _refresh() {
    ref.invalidate(entryCommentsProvider(widget.entryId));
    ref.invalidate(entryCommentCountsProvider);
  }

  String _message(Object e, AppStrings s) =>
      e.toString().contains('ENTRY_CHANGED')
      ? tr(
          s,
          'এই এন্ট্রিটি এর মধ্যে বদলানো বা মুছে ফেলা হয়েছে। তালিকা থেকে আবার খুলুন।',
          'This entry was changed or removed. Open it again from the list.',
        )
      : tr(
          s,
          'মন্তব্যটি সেভ হয়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।',
          'The comment was not saved. Check the internet and try again.',
        );

  Future<void> _send(ActiveFamilyContext membership, AppStrings s) async {
    final String body = _text.text.trim();
    if (body.isEmpty || _busy) {
      return;
    }
    if (_sentText != null && _sentText != body) {
      _commentId = _uuid.v4();
    }
    _sentText = body;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(entryCommentsRepositoryProvider)
          .add(
            commentId: _commentId,
            entryId: widget.entryId,
            authorMemberId: membership.member.id,
            body: body,
          );
      if (!mounted) {
        return;
      }
      _refresh();
      setState(() {
        _busy = false;
        _commentId = _uuid.v4();
        _sentText = null;
        _text.clear();
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _message(e, s);
        });
      }
    }
  }

  Future<void> _delete(EntryComment comment, AppStrings s) async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(tr(s, 'মন্তব্যটি মুছবেন?', 'Delete this comment?')),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(c).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            key: const Key('confirm_delete_comment'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.expenseFill,
              minimumSize: const Size(100, 42),
            ),
            onPressed: () => Navigator.of(c).pop(true),
            child: Text(tr(s, 'মুছুন', 'Delete')),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) {
      return;
    }
    try {
      await ref.read(entryCommentsRepositoryProvider).delete(comment.id);
      if (mounted) {
        _refresh();
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = tr(
            s,
            'মন্তব্যটি মোছা যায়নি। আবার চেষ্টা করুন।',
            'The comment was not deleted. Try again.',
          ),
        );
      }
    }
  }

  String _when(DateTime t, AppStrings s) {
    final int hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final String clock =
        '$hour:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
    String n(String v) => PaisaFormatter.toLocalizedDigits(v, s.locale);
    return '${n('${t.day}')} ${s.monthName(t.month)}, ${n(clock)}';
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    if (membership == null) {
      return const SizedBox.shrink();
    }
    final AsyncValue<List<EntryComment>> async = ref.watch(
      entryCommentsProvider(widget.entryId),
    );
    final List<EntryComment> comments = async.value ?? const <EntryComment>[];
    if (!widget.canWrite && comments.isEmpty) {
      return const SizedBox.shrink();
    }
    final List<FamilyMember> members =
        ref.watch(familyLedgerMetadataProvider).value?.members ??
        const <FamilyMember>[];
    String nameOf(String id) =>
        members.where((FamilyMember m) => m.id == id).firstOrNull?.displayName ??
        tr(s, 'সদস্য', 'Member');

    return Column(
      key: const Key('entry_comments_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          comments.isEmpty
              ? tr(s, 'মন্তব্য', 'Comments')
              : '${tr(s, 'মন্তব্য', 'Comments')} (${PaisaFormatter.toLocalizedDigits('${comments.length}', s.locale)})',
          style: TextStyle(
            fontSize: AppText.label,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        if (async.hasError)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              tr(s, 'মন্তব্য আনা যায়নি', 'Could not load comments'),
              style: TextStyle(
                fontSize: AppText.small,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        for (final EntryComment c in comments)
          Container(
            key: Key('comment_${c.id}'),
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            decoration: BoxDecoration(
              color: AppColors.surfaceMuted,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${nameOf(c.authorMemberId)} · ${_when(c.createdAt, s)}',
                        style: TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        c.body,
                        style: TextStyle(
                          fontSize: AppText.body,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (c.authorMemberId == membership.member.id)
                  IconButton(
                    key: Key('delete_comment_${c.id}'),
                    onPressed: () => _delete(c, s),
                    tooltip: tr(s, 'মন্তব্য মুছুন', 'Delete comment'),
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: AppColors.textSecondary,
                    ),
                  )
                else
                  const SizedBox(width: 8),
              ],
            ),
          ),
        if (widget.canWrite)
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('comment_input'),
                  controller: _text,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: kMaxCommentLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: tr(
                      s,
                      'যেমন: এটা কিসের খরচ?',
                      'e.g. What was this for?',
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                key: const Key('send_comment_button'),
                onPressed: _busy ? null : () => _send(membership, s),
                tooltip: tr(s, 'মন্তব্য পাঠান', 'Send comment'),
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.brandFill,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(48, 48),
                ),
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.send_rounded, size: 20),
              ),
            ],
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: TextStyle(
                fontSize: AppText.small,
                fontWeight: FontWeight.w600,
                color: AppColors.expenseRed,
              ),
            ),
          ),
      ],
    );
  }
}
