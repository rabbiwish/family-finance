import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../auth/auth_repository.dart';
import 'onboarding_repository.dart';

/// QR scanner & manual invite-code fallback screen for joining an existing family.
class QrScanJoinScreen extends ConsumerStatefulWidget {
  const QrScanJoinScreen({super.key});

  @override
  ConsumerState<QrScanJoinScreen> createState() => _QrScanJoinScreenState();
}

class _QrScanJoinScreenState extends ConsumerState<QrScanJoinScreen> {
  final MobileScannerController _scannerController = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const <BarcodeFormat>[BarcodeFormat.qrCode],
  );
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _displayNameController = TextEditingController();
  final TextEditingController _tokenController = TextEditingController();

  bool _isJoining = false;
  bool _prefilledName = false;
  String? _errorMessage;
  String? _lastScannedRaw;
  DateTime? _lastScanAt;

  @override
  void dispose() {
    _scannerController.dispose();
    _displayNameController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  void _prefillNameIfNeeded(AuthUserSnapshot? user) {
    if (_prefilledName || user == null) {
      return;
    }
    final String? name = user.displayName;
    if (name != null && name.trim().isNotEmpty) {
      _displayNameController.text = name.trim();
    }
    _prefilledName = true;
  }

  void _reportError(String message) {
    if (!mounted) {
      return;
    }
    setState(() => _errorMessage = message);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: AppColors.expenseFill,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  String _mapJoinError(Object error, AppStrings strings) {
    if (error is FormatException) {
      return strings.invalidQrError;
    }
    final String raw = error is PostgrestException
        ? error.message
        : error.toString();
    if (raw.contains('INVALID_OR_EXPIRED_INVITE')) {
      return strings.invalidQrError;
    }
    if (raw.contains('ALREADY_IN_FAMILY')) {
      return strings.isBengali
          ? 'আপনি ইতিমধ্যেই একটি সক্রিয় পরিবারের সদস্য'
          : 'You already belong to an active family';
    }
    return strings.genericError;
  }

  void _handleBarcodeCapture(BarcodeCapture capture) {
    if (_isJoining || capture.barcodes.isEmpty) {
      return;
    }
    for (final Barcode barcode in capture.barcodes) {
      final String? raw = barcode.rawValue ?? barcode.displayValue;
      if (raw == null || raw.trim().isEmpty) {
        continue;
      }
      final DateTime now = DateTime.now();
      if (raw == _lastScannedRaw &&
          _lastScanAt != null &&
          now.difference(_lastScanAt!) < const Duration(seconds: 3)) {
        return;
      }
      _lastScannedRaw = raw;
      _lastScanAt = now;
      _handleScannedPayload(raw);
      return;
    }
  }

  void _handleScannedPayload(String rawPayload) {
    final AppStrings strings = AppStrings.of(ref.read(appLocaleProvider));
    final String? token = extractInviteToken(rawPayload);
    if (token == null) {
      _reportError(strings.invalidQrError);
      return;
    }
    setState(() {
      _errorMessage = null;
      _tokenController.text = token;
    });

    if (_displayNameController.text.trim().isNotEmpty) {
      _submitJoin(token);
    }
  }

  Future<void> _handleManualSubmit() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    final AppStrings strings = AppStrings.of(ref.read(appLocaleProvider));
    final String? token = extractInviteToken(_tokenController.text);
    if (token == null) {
      _reportError(strings.invalidQrError);
      return;
    }
    await _submitJoin(token);
  }

  Future<void> _submitJoin(String token) async {
    if (_isJoining) {
      return;
    }
    final AppStrings strings = AppStrings.of(ref.read(appLocaleProvider));
    final String displayName = _displayNameController.text.trim();
    if (displayName.isEmpty) {
      _reportError(
        strings.isBengali ? 'আপনার নাম লিখুন' : 'Enter your display name',
      );
      return;
    }

    setState(() {
      _isJoining = true;
      _errorMessage = null;
    });

    try {
      await ref.read(onboardingRepositoryProvider).joinFamilyByToken(
            token: token,
            displayName: displayName,
          );
      ref.invalidate(currentMembershipProvider);
    } catch (error) {
      _reportError(_mapJoinError(error, strings));
    } finally {
      if (mounted) {
        setState(() => _isJoining = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final AuthUserSnapshot? user = ref.watch(authStateProvider).value;
    _prefillNameIfNeeded(user);

    final TextTheme textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(strings.scanQrToJoin),
      ),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: SizedBox(
                        height: 240,
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            MobileScanner(
                              controller: _scannerController,
                              onDetect: _handleBarcodeCapture,
                              placeholderBuilder: (BuildContext context) =>
                                  ColoredBox(
                                color: AppColors.navyHeader,
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      const Icon(
                                        Icons.qr_code_scanner_rounded,
                                        color: Colors.white70,
                                        size: 40,
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        strings.loading,
                                        style: const TextStyle(
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              errorBuilder: (
                                BuildContext context,
                                MobileScannerException error,
                              ) {
                                return ColoredBox(
                                  color: AppColors.navyHeader,
                                  child: Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(20),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: <Widget>[
                                          const Icon(
                                            Icons.videocam_off_rounded,
                                            color: Colors.white70,
                                            size: 36,
                                          ),
                                          const SizedBox(height: 10),
                                          Text(
                                            strings.isBengali
                                                ? 'ক্যামেরা চালু করা যায়নি — নিচে ইনভাইট কোড লিখুন'
                                                : 'Camera unavailable — enter invite code below',
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: AppText.label,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                            IgnorePointer(
                              child: Center(
                                child: Container(
                                  width: 170,
                                  height: 170,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(22),
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.9),
                                      width: 2.5,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: AppTheme.elevatedCardDecoration(),
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Text(
                              strings.enterCodeInstead,
                              style: textTheme.titleMedium,
                            ),
                            const SizedBox(height: 14),
                            TextFormField(
                              key: const Key('join-display-name-input'),
                              controller: _displayNameController,
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(
                                labelText: strings.yourDisplayNameLabel,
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
                            const SizedBox(height: 12),
                            TextFormField(
                              key: const Key('manual-invite-input'),
                              controller: _tokenController,
                              textInputAction: TextInputAction.done,
                              onChanged: (_) {
                                if (_errorMessage != null) {
                                  setState(() => _errorMessage = null);
                                }
                              },
                              onFieldSubmitted: (_) =>
                                  _isJoining ? null : _handleManualSubmit(),
                              decoration: InputDecoration(
                                labelText: strings.manualInviteCodeLabel,
                                hintText: 'familyfinance://join?token=...',
                                prefixIcon: const Icon(Icons.vpn_key_outlined),
                              ),
                              validator: (String? value) {
                                if (value == null || value.trim().isEmpty) {
                                  return strings.invalidQrError;
                                }
                                return null;
                              },
                            ),
                            if (_errorMessage != null) ...<Widget>[
                              const SizedBox(height: 12),
                              Container(
                                key: const Key('qr-error-banner'),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppColors.expenseSoft,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: AppColors.expenseRed
                                        .withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Icon(
                                      Icons.error_outline_rounded,
                                      color: AppColors.expenseRed,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _errorMessage!,
                                        style: textTheme.bodyMedium?.copyWith(
                                          color: AppColors.expenseRed,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 18),
                            FilledButton(
                              onPressed:
                                  _isJoining ? null : _handleManualSubmit,
                              child: _isJoining
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(strings.joinFamilyButton),
                            ),
                          ],
                        ),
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
