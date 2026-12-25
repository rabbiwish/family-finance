import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/models/accounting_models.dart';
import '../../../core/money/paisa_formatter.dart';
import '../../../core/theme/app_theme.dart';
import '../smart_entry_parser.dart';

/// Option 1: Compact 2-pill Smart Bar (`🎙️ মুখে বলুন` | `📋 SMS পেস্ট`)
/// embedded inside `QuickEntrySheet` right above the Amount box.
class SmartEntryPillBar extends StatefulWidget {
  const SmartEntryPillBar({
    super.key,
    required this.accounts,
    required this.locale,
    required this.currencySymbol,
    required this.onParsed,
  });

  final List<FamilyAccount> accounts;
  final AppLocale locale;
  final String currencySymbol;
  final ValueChanged<SmartParsedEntry> onParsed;

  @override
  State<SmartEntryPillBar> createState() => _SmartEntryPillBarState();
}

class _SmartEntryPillBarState extends State<SmartEntryPillBar> {
  final SpeechToText _speech = SpeechToText();
  final TextEditingController _manualController = TextEditingController();

  bool _speechReady = false;
  bool _isListening = false;
  bool _showManualBox = false;
  String _liveTranscript = '';
  String? _statusHint;
  SmartParsedEntry? _lastParsed;

  @override
  void dispose() {
    if (_isListening) {
      _speech.stop();
    }
    _manualController.dispose();
    super.dispose();
  }

  Future<void> _toggleVoice() async {
    final bool bn = widget.locale == AppLocale.bn;
    if (_isListening) {
      await _speech.stop();
      if (mounted) {
        setState(() => _isListening = false);
      }
      if (_liveTranscript.trim().isNotEmpty) {
        _parseAndApply(_liveTranscript);
      }
      return;
    }

    setState(() {
      _statusHint = null;
      _liveTranscript = '';
    });

    try {
      if (!_speechReady) {
        _speechReady = await _speech.initialize(
          onStatus: (String status) {
            if (!mounted) return;
            if (status == 'done' || status == 'notListening') {
              setState(() => _isListening = false);
            }
          },
          onError: (_) {
            if (!mounted) return;
            setState(() {
              _isListening = false;
              _showManualBox = true;
              _statusHint = bn
                  ? 'মাইক্রোফোন ব্যবহার করা যায়নি — নিচে লিখে বা কীবোর্ড মাইক দিয়ে বলুন'
                  : 'Mic unavailable — type or use keyboard mic below';
            });
          },
        );
      }
    } catch (_) {
      _speechReady = false;
    }

    if (!_speechReady) {
      if (mounted) {
        setState(() {
          _showManualBox = true;
          _statusHint = bn
              ? 'এই ডিভাইসে সরাসরি ভয়েস পাওয়া যায়নি — নিচে টাইপ বা কীবোর্ড মাইক ব্যবহার করুন'
              : 'Direct speech unavailable here — type or use keyboard mic below';
        });
      }
      return;
    }

    String? preferredLocale;
    try {
      final List<LocaleName> locales = await _speech.locales();
      final String targetPrefix = bn ? 'bn' : 'en';
      for (final LocaleName l in locales) {
        if (l.localeId.toLowerCase().startsWith(targetPrefix)) {
          preferredLocale = l.localeId;
          break;
        }
      }
    } catch (_) {
      preferredLocale = bn ? 'bn_BD' : 'en_US';
    }

    if (!mounted) return;
    setState(() {
      _isListening = true;
      _showManualBox = false;
    });

    try {
      await _speech.listen(
        listenOptions: SpeechListenOptions(
          localeId: preferredLocale,
          listenFor: const Duration(seconds: 20),
          pauseFor: const Duration(seconds: 3),
        ),
        onResult: (SpeechRecognitionResult result) {
          if (!mounted) return;
          setState(() => _liveTranscript = result.recognizedWords);
          if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
            setState(() => _isListening = false);
            _parseAndApply(result.recognizedWords);
          }
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _isListening = false;
          _showManualBox = true;
          _statusHint = bn
              ? 'ভয়েস শুরু করা যায়নি — নিচে লিখে বা পেস্ট করুন'
              : 'Could not start voice — type or paste below';
        });
      }
    }
  }

  Future<void> _handlePasteSms() async {
    final bool bn = widget.locale == AppLocale.bn;
    if (_isListening) {
      await _speech.stop();
      if (mounted) setState(() => _isListening = false);
    }

    String? clipText;
    try {
      final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain)
          .timeout(const Duration(milliseconds: 500));
      clipText = data?.text?.trim();
    } catch (_) {
      clipText = null;
    }

    if (clipText != null && clipText.isNotEmpty) {
      _manualController.text = clipText;
      _parseAndApply(clipText);
      return;
    }

    if (mounted) {
      setState(() {
        _showManualBox = !_showManualBox;
        _statusHint = _showManualBox
            ? (bn
                ? 'বিকাশ / ব্যাংক SMS বা যেকোনো কথা নিচে পেস্ট করে বিশ্লেষণ করুন'
                : 'Paste a bKash / bank SMS or sentence below and tap Parse')
            : null;
      });
    }
  }

  void _parseAndApply(String text) {
    final bool bn = widget.locale == AppLocale.bn;
    final SmartParsedEntry parsed = SmartEntryParser.parse(
      text,
      accounts: widget.accounts,
    );
    if (!parsed.hasAnyMatch) {
      setState(() {
        _showManualBox = true;
        _statusHint = bn
            ? 'কোনো টাকার পরিমাণ বা অ্যাকাউন্ট পাওয়া যায়নি। আবার চেষ্টা করুন।'
            : 'Could not detect an amount or account. Try editing the text.';
      });
      return;
    }

    setState(() {
      _lastParsed = parsed;
      _statusHint = null;
      _showManualBox = false;
    });
    widget.onParsed(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final bool bn = widget.locale == AppLocale.bn;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _SmartPillButton(
                key: const Key('smart_voice_entry_btn'),
                icon: _isListening
                    ? Icons.stop_circle_rounded
                    : Icons.mic_rounded,
                label: _isListening
                    ? (bn ? 'থামুন' : 'Stop')
                    : (bn ? 'মুখে বলুন' : 'Voice'),
                bg: _isListening
                    ? AppColors.expenseSoft
                    : AppColors.tealSoft,
                border: _isListening
                    ? AppColors.expenseLine
                    : AppColors.tealLine,
                fg: _isListening ? AppColors.expenseRed : AppColors.indigoStart,
                onTap: _toggleVoice,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SmartPillButton(
                key: const Key('smart_sms_paste_btn'),
                icon: Icons.content_paste_go_rounded,
                label: bn ? 'SMS পেস্ট' : 'Paste SMS',
                bg: AppColors.transferSoft,
                border: AppColors.transferLine,
                fg: AppColors.transferBlue,
                onTap: _handlePasteSms,
              ),
            ),
          ],
        ),
        if (_isListening) ...<Widget>[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: AppColors.brandFill,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.graphic_eq_rounded,
                  color: Colors.white,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _liveTranscript.isEmpty
                        ? (bn
                            ? 'শুনছি… বলুন: "৪৫০ টাকা কাঁচাবাজার ক্যাশ"'
                            : 'Listening… say "450 groceries from cash"')
                        : _liveTranscript,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_showManualBox) ...<Widget>[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.surfaceMuted,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TextField(
                  key: const Key('smart_manual_input_field'),
                  controller: _manualController,
                  maxLines: 3,
                  minLines: 2,
                  style: const TextStyle(fontSize: AppText.label),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: bn
                        ? 'যেমন: "আজ ৪৫০ টাকা কাঁচাবাজার ক্যাশ" বা বিকাশ/ব্যাংক SMS পেস্ট করুন'
                        : 'e.g. "450 groceries from cash" or paste bank/bKash SMS',
                    border: InputBorder.none,
                  ),
                ),
                const SizedBox(height: 6),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: 6,
                  children: <Widget>[
                    TextButton(
                      onPressed: () => setState(() {
                        _showManualBox = false;
                        _statusHint = null;
                      }),
                      child: Text(bn ? 'বন্ধ করুন' : 'Close'),
                    ),
                    FilledButton.icon(
                      key: const Key('smart_parse_submit_btn'),
                      onPressed: () {
                        if (_manualController.text.trim().isNotEmpty) {
                          _parseAndApply(_manualController.text);
                        }
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.brandFill,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(Icons.auto_awesome_rounded, size: 15),
                      label: Text(
                        bn ? 'অটো ফিলাপ' : 'Auto-fill',
                        style: const TextStyle(
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        if (_statusHint != null) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            _statusHint!,
            style: TextStyle(
              fontSize: AppText.small,
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        if (_lastParsed != null && _lastParsed!.hasAnyMatch) ...<Widget>[
          const SizedBox(height: 8),
          _DetectedChipsStrip(
            parsed: _lastParsed!,
            locale: widget.locale,
            currencySymbol: widget.currencySymbol,
            onDismiss: () => setState(() => _lastParsed = null),
          ),
        ],
      ],
    );
  }
}

class _SmartPillButton extends StatelessWidget {
  const _SmartPillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.bg,
    required this.border,
    required this.fg,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color bg;
  final Color border;
  final Color fg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: 17, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetectedChipsStrip extends StatelessWidget {
  const _DetectedChipsStrip({
    required this.parsed,
    required this.locale,
    required this.currencySymbol,
    required this.onDismiss,
  });

  final SmartParsedEntry parsed;
  final AppLocale locale;
  final String currencySymbol;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    final List<String> chips = <String>[];

    if (parsed.amountPaisa != null && parsed.amountPaisa! > 0) {
      chips.add(
        '✓ ${PaisaFormatter.format(parsed.amountPaisa!, symbol: currencySymbol, locale: locale)}',
      );
    }
    if (parsed.feePaisa != null && parsed.feePaisa! > 0) {
      chips.add(
        '✓ ${bn ? 'ফি' : 'Fee'} ${PaisaFormatter.format(parsed.feePaisa!, symbol: currencySymbol, locale: locale)}',
      );
    }
    if (parsed.category != null) {
      chips.add('✓ ${parsed.category!.name}');
    }
    if (parsed.fromAccount != null) {
      chips.add('✓ ${parsed.fromAccount!.name}');
    }
    if (parsed.toAccount != null) {
      chips.add('✓ → ${parsed.toAccount!.name}');
    }
    if (parsed.entryDate != null) {
      final DateTime d = parsed.entryDate!;
      chips.add(
        '✓ ${PaisaFormatter.toLocalizedDigits('${d.day}/${d.month}', locale)}',
      );
    }

    if (chips.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: AppColors.incomeSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.incomeLine),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: chips
                  .map(
                    (String text) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.incomeSoft,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        text,
                        style: TextStyle(
                          fontSize: AppText.caption,
                          fontWeight: FontWeight.w700,
                          color: AppColors.incomeGreen,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: onDismiss,
            icon: Icon(
              Icons.close_rounded,
              size: 16,
              color: AppColors.incomeGreen,
            ),
          ),
        ],
      ),
    );
  }
}
