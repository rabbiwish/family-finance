import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import 'app_updater_provider.dart';

/// Opens the in-app APK download and installation dialog.
///
/// On Android with a direct `.apk` URL, downloads with a live progress bar
/// (`0% -> 100%`) and automatically invokes Android's package installer.
/// Falls back to opening the URL externally when not on Android or when the URL
/// is a web download page.
Future<void> showInAppUpdateDialog(
  BuildContext context, {
  required String versionName,
  required String downloadUrl,
  String releaseNotes = '',
  String apkFileName = 'family-finance-update.apk',
  int? apkSizeBytes,
  bool isForceUpdate = false,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !isForceUpdate,
    builder: (BuildContext dialogContext) => _InAppUpdateDialog(
      versionName: versionName,
      downloadUrl: downloadUrl,
      releaseNotes: releaseNotes,
      apkFileName: apkFileName,
      apkSizeBytes: apkSizeBytes,
      isForceUpdate: isForceUpdate,
    ),
  );
}

enum _UpdatePhase { idle, downloading, needsPermission, installerOpened, error }

class _InAppUpdateDialog extends ConsumerStatefulWidget {
  const _InAppUpdateDialog({
    required this.versionName,
    required this.downloadUrl,
    required this.releaseNotes,
    required this.apkFileName,
    required this.apkSizeBytes,
    required this.isForceUpdate,
  });

  final String versionName;
  final String downloadUrl;
  final String releaseNotes;
  final String apkFileName;
  final int? apkSizeBytes;
  final bool isForceUpdate;

  @override
  ConsumerState<_InAppUpdateDialog> createState() => _InAppUpdateDialogState();
}

class _InAppUpdateDialogState extends ConsumerState<_InAppUpdateDialog> {
  _UpdatePhase _phase = _UpdatePhase.idle;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  String? _downloadedFilePath;
  String? _errorText;

  bool get _canUseInAppApk =>
      ref.read(appUpdaterServiceProvider).isSupported &&
      widget.downloadUrl.trim().toLowerCase().contains('.apk');

  Future<void> _startUpdate(bool isBn) async {
    final String url = widget.downloadUrl.trim();
    if (url.isEmpty) {
      setState(() {
        _phase = _UpdatePhase.error;
        _errorText = isBn
            ? 'ডাউনলোড লিংক পাওয়া যায়নি'
            : 'Update download URL is missing';
      });
      return;
    }

    if (!_canUseInAppApk) {
      final Uri? uri = Uri.tryParse(url);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      if (mounted && !widget.isForceUpdate) {
        Navigator.of(context).pop();
      }
      return;
    }

    setState(() {
      _phase = _UpdatePhase.downloading;
      _receivedBytes = 0;
      _totalBytes = widget.apkSizeBytes ?? 0;
      _errorText = null;
    });

    try {
      final AppUpdaterService service = ref.read(appUpdaterServiceProvider);
      final String localPath = await service.downloadApk(
        url: url,
        fileName: widget.apkFileName,
        onProgress: (int received, int total) {
          if (!mounted) {
            return;
          }
          setState(() {
            _receivedBytes = received;
            if (total > 0) {
              _totalBytes = total;
            }
          });
        },
      );
      if (!mounted) {
        return;
      }
      _downloadedFilePath = localPath;
      await _triggerInstall(isBn);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _UpdatePhase.error;
        _errorText = isBn
            ? 'ডাউনলোড ব্যর্থ হয়েছে। ইন্টারনেট সংযোগ যাচাই করে আবার চেষ্টা করুন।'
            : 'Download failed. Check your connection and try again.';
      });
    }
  }

  Future<void> _triggerInstall(bool isBn) async {
    final String? path = _downloadedFilePath;
    if (path == null) {
      return;
    }
    try {
      final String status =
          await ref.read(appUpdaterServiceProvider).installApk(path);
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = status == 'NEEDS_PERMISSION'
            ? _UpdatePhase.needsPermission
            : _UpdatePhase.installerOpened;
        _errorText = null;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _UpdatePhase.error;
        _errorText = isBn
            ? 'ইনস্টলার খোলা যায়নি। আবার চেষ্টা করুন।'
            : 'Could not open Android installer. Please try again.';
      });
    }
  }

  String _formatMb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool isBn = locale == AppLocale.bn;
    final int effectiveTotal =
        _totalBytes > 0 ? _totalBytes : (widget.apkSizeBytes ?? 0);
    final double? progressValue =
        effectiveTotal > 0 ? (_receivedBytes / effectiveTotal).clamp(0.0, 1.0) : null;
    final int percent = progressValue != null ? (progressValue * 100).round() : 0;

    return PopScope(
      canPop: !widget.isForceUpdate && _phase != _UpdatePhase.downloading,
      child: AlertDialog(
        key: const Key('in_app_update_dialog'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Row(
          children: <Widget>[
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.tealSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.system_update_rounded,
                color: AppColors.indigoStart,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    isBn ? 'নতুন আপডেট এসেছে' : 'New Update Available',
                    style: const TextStyle(
                      fontSize: AppText.title,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'v${widget.versionName}${effectiveTotal > 0 ? ' · ${_formatMb(effectiveTotal)} MB' : ''}',
                    style: TextStyle(
                      fontSize: AppText.small,
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (widget.releaseNotes.trim().isNotEmpty) ...<Widget>[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceMuted,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Text(
                    widget.releaseNotes.trim(),
                    style: TextStyle(
                      fontSize: AppText.label,
                      height: 1.4,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
              ] else ...<Widget>[
                Text(
                  isBn
                      ? 'নতুন ফিচার ও উন্নতির জন্য Family Finance v${widget.versionName} আপডেট করে নিন।'
                      : 'Update to Family Finance v${widget.versionName} for the latest features and fixes.',
                  style: TextStyle(
                    fontSize: AppText.body,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
              ],
              if (_phase == _UpdatePhase.downloading) ...<Widget>[
                LinearProgressIndicator(
                  key: const Key('update_progress_bar'),
                  value: progressValue,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(999),
                  color: AppColors.indigoStart,
                  backgroundColor: AppColors.borderSubtle,
                ),
                const SizedBox(height: 8),
                Text(
                  effectiveTotal > 0
                      ? (isBn
                          ? 'ডাউনলোড হচ্ছে... $percent% (${_formatMb(_receivedBytes)} / ${_formatMb(effectiveTotal)} MB)'
                          : 'Downloading... $percent% (${_formatMb(_receivedBytes)} / ${_formatMb(effectiveTotal)} MB)')
                      : (isBn
                          ? 'ডাউনলোড হচ্ছে... ${_formatMb(_receivedBytes)} MB'
                          : 'Downloading... ${_formatMb(_receivedBytes)} MB'),
                  key: const Key('update_progress_label'),
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w600,
                    color: AppColors.indigoStart,
                  ),
                ),
              ],
              if (_phase == _UpdatePhase.needsPermission) ...<Widget>[
                Container(
                  key: const Key('update_permission_notice'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warningSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    isBn
                        ? 'APK ডাউনলোড হয়ে গেছে! সেটিংস থেকে "Install unknown apps" অনুমতি চালু করে ফিরে আসুন এবং নিচের "ইনস্টল করুন" বাটনে ট্যাপ করুন।'
                        : 'APK downloaded! Enable "Install unknown apps" in Settings, return here, and tap "Install Now".',
                    style: TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w600,
                      color: AppColors.warningText,
                    ),
                  ),
                ),
              ],
              if (_phase == _UpdatePhase.installerOpened) ...<Widget>[
                Container(
                  key: const Key('update_installer_opened_notice'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.incomeSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    isBn
                        ? 'ইনস্টলার খোলা হয়েছে। আপডেট সম্পন্ন করতে Android স্ক্রিনে "Update / Install" ট্যাপ করুন।'
                        : 'Installer opened. Tap "Update / Install" on the Android prompt to finish.',
                    style: TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w600,
                      color: AppColors.incomeGreen,
                    ),
                  ),
                ),
              ],
              if (_phase == _UpdatePhase.error && _errorText != null) ...<Widget>[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.expenseSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _errorText!,
                    style: TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w600,
                      color: AppColors.expenseRed,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: <Widget>[
          if (!widget.isForceUpdate && _phase != _UpdatePhase.downloading)
            TextButton(
              key: const Key('dismiss_in_app_update_button'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(isBn ? 'পরে করব' : 'Later'),
            ),
          if (_phase == _UpdatePhase.needsPermission ||
              _phase == _UpdatePhase.installerOpened)
            FilledButton.icon(
              key: const Key('retry_install_apk_button'),
              onPressed: () => _triggerInstall(isBn),
              icon: const Icon(Icons.install_mobile_rounded, size: 18),
              label: Text(isBn ? 'ইনস্টল করুন' : 'Install Now'),
            )
          else
            FilledButton.icon(
              key: const Key('start_in_app_update_button'),
              onPressed: _phase == _UpdatePhase.downloading
                  ? null
                  : () => _startUpdate(isBn),
              icon: _phase == _UpdatePhase.downloading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.download_rounded, size: 18),
              label: Text(
                _phase == _UpdatePhase.error
                    ? (isBn ? 'আবার চেষ্টা করুন' : 'Retry')
                    : (isBn ? 'এখনই আপডেট করুন' : 'Update Now'),
              ),
            ),
        ],
      ),
    );
  }
}
