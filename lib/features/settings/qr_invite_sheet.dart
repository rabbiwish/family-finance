import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../assets/assets_repository.dart';
import '../assets/head_account_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';

/// Opens the Head-only QR Invite bottom sheet generating a 15-minute token.
Future<void> showQrInviteSheet(BuildContext context) {
  return showBlurredModalSheet<void>(
    context,
    child: const QrInviteSheet(),
  );
}

/// Modal sheet displaying a live 15-minute QR family invite code, MM:SS
/// countdown timer, copyable code fallback, and revoke/regenerate actions.
class QrInviteSheet extends ConsumerStatefulWidget {
  const QrInviteSheet({super.key});

  @override
  ConsumerState<QrInviteSheet> createState() => _QrInviteSheetState();
}

class _QrInviteSheetState extends ConsumerState<QrInviteSheet> {
  Timer? _countdownTimer;
  Timer? _copiedResetTimer;

  FamilyInvitePayload? _invite;
  Duration _remaining = Duration.zero;
  bool _isLoading = true;
  bool _isMutating = false;
  bool _copied = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() => _generateInvite(resetLoadingState: false));
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _copiedResetTimer?.cancel();
    super.dispose();
  }

  Future<String?> _resolveFamilyId() async {
    final ActiveFamilyContext? cached =
        ref.read(currentMembershipProvider).value;
    if (cached != null) {
      return cached.family.id;
    }
    final ActiveFamilyContext? loaded =
        await ref.read(currentMembershipProvider.future);
    return loaded?.family.id;
  }

  Future<void> _generateInvite({bool resetLoadingState = true}) async {
    _countdownTimer?.cancel();
    _copiedResetTimer?.cancel();
    if (!mounted) {
      return;
    }
    if (resetLoadingState) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
        _copied = false;
      });
    }

    final AppStrings strings = AppStrings.of(ref.read(appLocaleProvider));
    try {
      final String? familyId = await _resolveFamilyId();
      if (familyId == null) {
        throw StateError('NO_ACTIVE_FAMILY');
      }
      final FamilyInvitePayload payload = await ref
          .read(assetsAndSettingsRepositoryProvider)
          .createFamilyInvite(familyId);

      if (!mounted) {
        return;
      }

      setState(() {
        _invite = payload;
        _isLoading = false;
        _remaining = _clampPositive(
          payload.expiresAt.toUtc().difference(DateTime.now().toUtc()),
        );
      });
      _startCountdown(payload.expiresAt);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isLoading = false;
        _errorMessage = mapHeadAdminError(error, strings);
      });
    }
  }

  Duration _clampPositive(Duration d) =>
      d.isNegative ? Duration.zero : d;

  void _startCountdown(DateTime expiresAt) {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(
      const Duration(seconds: 1),
      (Timer timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        final Duration wallRemaining =
            expiresAt.toUtc().difference(DateTime.now().toUtc());
        final Duration tickedRemaining =
            _remaining - const Duration(seconds: 1);
        final Duration next =
            wallRemaining < tickedRemaining ? wallRemaining : tickedRemaining;
        if (next <= Duration.zero) {
          timer.cancel();
          setState(() => _remaining = Duration.zero);
        } else {
          setState(() => _remaining = next);
        }
      },
    );
  }

  Future<void> _revokeAndRegenerate() async {
    if (_isLoading || _isMutating) {
      return;
    }
    final AppStrings strings = AppStrings.of(ref.read(appLocaleProvider));
    final FamilyInvitePayload? current = _invite;

    setState(() {
      _isMutating = true;
      _errorMessage = null;
    });

    try {
      if (current != null) {
        await ref
            .read(assetsAndSettingsRepositoryProvider)
            .revokeFamilyInvite(current.inviteId);
      }
      if (!mounted) {
        return;
      }
      setState(() => _isMutating = false);
      await _generateInvite();
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isMutating = false;
        _errorMessage = mapHeadAdminError(error, strings);
      });
    }
  }

  Future<void> _revokeAndClose() async {
    if (_isLoading || _isMutating) {
      return;
    }
    final AppStrings strings = AppStrings.of(ref.read(appLocaleProvider));
    final FamilyInvitePayload? current = _invite;
    if (current == null) {
      Navigator.of(context).pop();
      return;
    }

    setState(() {
      _isMutating = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(assetsAndSettingsRepositoryProvider)
          .revokeFamilyInvite(current.inviteId);
      _countdownTimer?.cancel();
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isMutating = false;
        _errorMessage = mapHeadAdminError(error, strings);
      });
    }
  }

  Future<void> _copyInviteUri(FamilyInvitePayload invite) async {
    try {
      await Clipboard.setData(ClipboardData(text: invite.qrUri));
    } catch (_) {
      return;
    }
    if (!mounted) {
      return;
    }
    _copiedResetTimer?.cancel();
    setState(() => _copied = true);
    _copiedResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _copied = false);
      }
    });
  }

  String _formatCountdown(Duration remaining, AppLocale locale) {
    final int totalSeconds = math.max(0, remaining.inSeconds);
    final String mm = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final String ss = (totalSeconds % 60).toString().padLeft(2, '0');
    return PaisaFormatter.toLocalizedDigits('$mm:$ss', locale);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(currentMembershipProvider);
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.9;
    final FamilyInvitePayload? invite = _invite;
    final bool isExpired = invite != null && _remaining <= Duration.zero;

    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.cardWhite,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.borderSubtle,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          strings.showQrInvite,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        key: const Key('qr_close_button'),
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    strings.isBengali
                        ? 'নতুন সদস্যের ফোনে এই QR কোডটি স্ক্যান করুন অথবা ইনভাইট কোডটি শেয়ার করুন।'
                        : 'Ask the joining member to scan this QR code or enter the invite code manually.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 18),
                  if (_isLoading)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: AppColors.indigoStart,
                        ),
                      ),
                    )
                  else if (_errorMessage != null && invite == null)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: AppColors.expenseSoft,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        children: <Widget>[
                          Text(
                            _errorMessage!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppColors.expenseRed,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _generateInvite,
                            child: Text(strings.retry),
                          ),
                        ],
                      ),
                    )
                  else if (invite != null) ...<Widget>[
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: AppColors.cardWhite,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: AppColors.borderSubtle),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color:
                                  AppColors.navyHeader.withValues(alpha: 0.08),
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: QrImageView(
                          key: const Key('qr_invite_image'),
                          data: invite.qrUri,
                          size: 220,
                          backgroundColor: Colors.white,
                          eyeStyle: QrEyeStyle(
                            eyeShape: QrEyeShape.square,
                            color: AppColors.navyHeader,
                          ),
                          dataModuleStyle: QrDataModuleStyle(
                            dataModuleShape: QrDataModuleShape.square,
                            color: AppColors.navyHeader,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: isExpired
                              ? AppColors.expenseSoft
                              : AppColors.transferSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.timer_outlined,
                              size: 16,
                              color: isExpired
                                  ? AppColors.expenseRed
                                  : AppColors.indigoStart,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '${strings.inviteExpiresIn}: ',
                              style: TextStyle(
                                fontSize: AppText.label,
                                fontWeight: FontWeight.w600,
                                color: isExpired
                                    ? AppColors.expenseRed
                                    : AppColors.textPrimary,
                              ),
                            ),
                            Text(
                              _formatCountdown(_remaining, locale),
                              key: const Key('qr_countdown_timer'),
                              style: TextStyle(
                                fontSize: AppText.body,
                                fontWeight: FontWeight.w700,
                                color: isExpired
                                    ? AppColors.expenseRed
                                    : AppColors.indigoStart,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceMuted,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  strings.manualInviteCodeLabel,
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                                const SizedBox(height: 3),
                                SelectableText(
                                  invite.token,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontFamily: 'Inter',
                                    fontSize: AppText.label,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton.icon(
                            key: const Key('qr_copy_button'),
                            onPressed: () => _copyInviteUri(invite),
                            icon: Icon(
                              _copied
                                  ? Icons.check_rounded
                                  : Icons.copy_rounded,
                              size: 16,
                            ),
                            label: Text(
                              _copied
                                  ? (strings.isBengali ? 'কপি হয়েছে' : 'Copied')
                                  : (strings.isBengali ? 'কপি' : 'Copy'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_errorMessage != null) ...<Widget>[
                      const SizedBox(height: 10),
                      Text(
                        _errorMessage!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w600,
                          color: AppColors.expenseRed,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      key: const Key('qr_regenerate_button'),
                      onPressed: _isMutating ? null : _revokeAndRegenerate,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(
                        strings.isBengali
                            ? 'নতুন কোড তৈরি / বাতিল করুন'
                            : strings.revokeAndRegenerate,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      key: const Key('qr_revoke_close_button'),
                      onPressed: _isMutating ? null : _revokeAndClose,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.expenseRed,
                      ),
                      child: Text(
                        strings.isBengali
                            ? 'বর্তমান কোড বাতিল করুন'
                            : 'Revoke Current Invite',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
