import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../auth/auth_repository.dart';
import '../auth/login_screen.dart';
import 'onboarding_repository.dart';

/// Onboarding screen allowing authenticated users without an active family
/// to either create a new family (as HEAD) or join via QR invite scan.
class FamilySetupScreen extends ConsumerStatefulWidget {
  const FamilySetupScreen({super.key});

  @override
  ConsumerState<FamilySetupScreen> createState() => _FamilySetupScreenState();
}

class _FamilySetupScreenState extends ConsumerState<FamilySetupScreen> {
  final GlobalKey<FormState> _createFormKey = GlobalKey<FormState>();
  final TextEditingController _familyNameController = TextEditingController();
  final TextEditingController _displayNameController = TextEditingController();

  String _currencyCode = 'BDT';
  String _currencySymbol = '৳';
  bool _isCreating = false;
  bool _prefilledName = false;

  static const List<({String code, String symbol, String label})> _currencies =
      <({String code, String symbol, String label})>[
    (code: 'BDT', symbol: '৳', label: 'BDT (৳)'),
    (code: 'USD', symbol: '\$', label: 'USD (\$)'),
    (code: 'EUR', symbol: '€', label: 'EUR (€)'),
  ];

  @override
  void dispose() {
    _familyNameController.dispose();
    _displayNameController.dispose();
    super.dispose();
  }

  void _prefillDisplayNameIfNeeded(AuthUserSnapshot? user) {
    if (_prefilledName || user == null) {
      return;
    }
    final String? name = user.displayName;
    if (name != null && name.trim().isNotEmpty) {
      _displayNameController.text = name.trim();
    }
    _prefilledName = true;
  }

  void _showError(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: AppColors.expenseRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  String _mapCreateError(Object error, AppStrings strings) {
    final String raw = error is PostgrestException
        ? error.message
        : error.toString();
    if (raw.contains('ALREADY_IN_FAMILY')) {
      return strings.isBengali
          ? 'আপনি ইতিমধ্যেই একটি সক্রিয় পরিবারের সদস্য'
          : 'You already belong to an active family';
    }
    return strings.genericError;
  }

  Future<void> _handleCreateFamily() async {
    if (!_createFormKey.currentState!.validate()) {
      return;
    }
    final AppStrings strings = AppStrings.of(ref.read(appLocaleProvider));
    setState(() => _isCreating = true);
    try {
      await ref.read(onboardingRepositoryProvider).createFamily(
            familyName: _familyNameController.text,
            displayName: _displayNameController.text,
            currencyCode: _currencyCode,
            currencySymbol: _currencySymbol,
          );
      ref.invalidate(currentMembershipProvider);
    } catch (error) {
      _showError(_mapCreateError(error, strings));
    } finally {
      if (mounted) {
        setState(() => _isCreating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final AuthUserSnapshot? user = ref.watch(authStateProvider).value;
    final AsyncValue<ActiveFamilyContext?> membershipAsync =
        ref.watch(currentMembershipProvider);

    _prefillDisplayNameIfNeeded(user);

    final TextTheme textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        const LanguageTogglePill(),
                        TextButton.icon(
                          onPressed: _isCreating
                              ? null
                              : () =>
                                  ref.read(authRepositoryProvider).signOut(),
                          icon: const Icon(Icons.logout_rounded, size: 18),
                          label: Text(strings.logout),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      strings.setupTitle,
                      style: textTheme.headlineMedium,
                    ),
                    if (user?.email != null) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        user!.email!,
                        style: textTheme.bodyMedium,
                      ),
                    ],
                    const SizedBox(height: 18),
                    if (membershipAsync.hasError) ...<Widget>[
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.expenseSoft,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: AppColors.expenseRed.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            const Icon(
                              Icons.wifi_off_rounded,
                              color: AppColors.expenseRed,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                strings.genericError,
                                style: textTheme.bodyMedium?.copyWith(
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () =>
                                  ref.invalidate(currentMembershipProvider),
                              child: Text(strings.retry),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: AppTheme.elevatedCardDecoration(),
                      child: Form(
                        key: _createFormKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: AppColors.indigoStart
                                        .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: const Icon(
                                    Icons.home_work_rounded,
                                    color: AppColors.indigoStart,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    strings.createNewFamily,
                                    style: textTheme.titleLarge,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _familyNameController,
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(
                                labelText: strings.familyNameLabel,
                                hintText: strings.isBengali
                                    ? 'যেমন: রহমান পরিবার'
                                    : 'e.g. Rahman Family',
                                prefixIcon:
                                    const Icon(Icons.diversity_3_rounded),
                              ),
                              validator: (String? value) {
                                if (value == null || value.trim().isEmpty) {
                                  return strings.isBengali
                                      ? 'পরিবারের নাম লিখুন'
                                      : 'Enter your family name';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _displayNameController,
                              textInputAction: TextInputAction.done,
                              decoration: InputDecoration(
                                labelText: strings.yourDisplayNameLabel,
                                hintText: strings.isBengali
                                    ? 'যেমন: রকিব'
                                    : 'e.g. Rakib',
                                prefixIcon:
                                    const Icon(Icons.person_outline_rounded),
                              ),
                              validator: (String? value) {
                                if (value == null || value.trim().isEmpty) {
                                  return strings.isBengali
                                      ? 'আপনার নাম লিখুন'
                                      : 'Enter your display name';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 14),
                            Text(
                              strings.currencyLabel,
                              style: textTheme.labelSmall,
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: _currencies
                                  .map(
                                    (currency) => ChoiceChip(
                                      label: Text(currency.label),
                                      selected: _currencyCode == currency.code,
                                      onSelected: _isCreating
                                          ? null
                                          : (bool selected) {
                                              if (selected) {
                                                setState(() {
                                                  _currencyCode = currency.code;
                                                  _currencySymbol =
                                                      currency.symbol;
                                                });
                                              }
                                            },
                                    ),
                                  )
                                  .toList(),
                            ),
                            const SizedBox(height: 18),
                            FilledButton(
                              onPressed:
                                  _isCreating ? null : _handleCreateFamily,
                              child: _isCreating
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(strings.createNewFamily),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: AppTheme.elevatedCardDecoration(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: AppColors.transferSoft,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: const Icon(
                                  Icons.qr_code_scanner_rounded,
                                  color: AppColors.royalBlue,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  strings.scanQrToJoin,
                                  style: textTheme.titleLarge,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            strings.isBengali
                                ? 'পরিবারের প্রধানের দেখানো QR কোড স্ক্যান করে যোগ দিন অথবা ম্যানুয়াল ইনভাইট কোড দিন।'
                                : 'Scan the QR code shown by your family head or enter an invite code manually.',
                            style: textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 16),
                          OutlinedButton.icon(
                            onPressed: _isCreating
                                ? null
                                : () => context.push('/setup/scan-qr'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(double.infinity, 50),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                              side: const BorderSide(
                                color: AppColors.indigoStart,
                                width: 1.25,
                              ),
                              foregroundColor: AppColors.indigoStart,
                            ),
                            icon: const Icon(Icons.qr_code_2_rounded),
                            label: Text(strings.scanQrToJoin),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
