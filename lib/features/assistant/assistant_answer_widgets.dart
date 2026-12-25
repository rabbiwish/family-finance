import 'package:flutter_tts/flutter_tts.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import 'ai_assistant_models.dart';

/// `**bold**` and `- ` lists; everything else is shown as written.
TextSpan assistantTextSpan(String text) {
  final String body = text.replaceAllMapped(
    RegExp(r'^[ \t]*[-*][ \t]+', multiLine: true),
    (_) => '• ',
  );
  final List<TextSpan> spans = <TextSpan>[];
  int at = 0;
  for (final RegExpMatch m in RegExp(r'\*\*([^*\n]+)\*\*').allMatches(body)) {
    if (m.start > at) spans.add(TextSpan(text: body.substring(at, m.start)));
    spans.add(
      TextSpan(
        text: m.group(1),
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
    );
    at = m.end;
  }
  spans.add(TextSpan(text: body.substring(at)));
  return TextSpan(children: spans);
}

class AssistantAnswerText extends StatelessWidget {
  const AssistantAnswerText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text.rich(
    assistantTextSpan(text),
    style: TextStyle(
      fontSize: AppText.body,
      color: AppColors.textPrimary,
      height: 1.5,
    ),
  );
}

/// Horizontal bars with the exact amounts beside them.
class AssistantChartView extends StatelessWidget {
  const AssistantChartView({
    super.key,
    required this.chart,
    required this.money,
  });

  final AssistantChart chart;
  final String Function(int paisa) money;

  @override
  Widget build(BuildContext context) {
    final int max = chart.points.fold<int>(
      1,
      (int m, ({String label, int paisa}) p) => p.paisa > m ? p.paisa : m,
    );
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(11, 10, 11, 5),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (chart.title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                chart.title,
                style: TextStyle(
                  fontSize: AppText.small,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          for (final ({String label, int paisa}) p in chart.points)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          p.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppText.small,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        money(p.paisa),
                        style: TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: p.paisa / max,
                      minHeight: 6,
                      color: AppColors.indigoStart,
                      backgroundColor: AppColors.indigoStart.withValues(
                        alpha: 0.1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class AssistantEntryTile extends StatelessWidget {
  const AssistantEntryTile({
    super.key,
    required this.entry,
    required this.dateLabel,
    required this.money,
    required this.onTap,
  });

  final AssistantEntryRef entry;
  final String dateLabel;
  final String Function(int paisa) money;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        color: AppColors.surfaceMuted,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: AppColors.borderSubtle),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 9, 6, 9),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        dateLabel,
                        style: TextStyle(
                          fontSize: AppText.caption,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  money(entry.amountPaisa),
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w800,
                    color: switch (entry.kind) {
                      'EXPENSE' => AppColors.expenseRed,
                      'INCOME' => AppColors.incomeGreen,
                      _ => AppColors.textPrimary,
                    },
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Copy, share, listen and thumbs under an answer.
class AssistantAnswerBar extends StatelessWidget {
  const AssistantAnswerBar({
    super.key,
    required this.bn,
    required this.rating,
    required this.canRate,
    required this.speaking,
    required this.onCopy,
    required this.onShare,
    required this.onSpeak,
    required this.onRate,
  });

  final bool bn;
  final int rating;
  final bool canRate;
  final bool speaking;
  final VoidCallback onCopy;
  final VoidCallback onShare;
  final VoidCallback onSpeak;
  final ValueChanged<int> onRate;

  Widget _icon(
    String key,
    IconData icon,
    String tip,
    VoidCallback onTap, {
    bool on = false,
  }) => IconButton(
    key: Key('assistant_answer_$key'),
    tooltip: tip,
    onPressed: onTap,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 40, height: 40),
    icon: Icon(
      icon,
      size: 18,
      color: on ? AppColors.indigoStart : AppColors.textSecondary,
    ),
  );

  @override
  Widget build(BuildContext context) => Row(
    children: <Widget>[
      _icon('copy', Icons.copy_rounded, bn ? 'কপি' : 'Copy', onCopy),
      _icon('share', Icons.ios_share_rounded, bn ? 'শেয়ার' : 'Share', onShare),
      _icon(
        'speak',
        speaking ? Icons.stop_circle_outlined : Icons.volume_up_outlined,
        speaking ? (bn ? 'থামান' : 'Stop') : (bn ? 'পড়ে শোনান' : 'Read aloud'),
        onSpeak,
        on: speaking,
      ),
      const Spacer(),
      if (canRate) ...<Widget>[
        _icon(
          'good',
          rating > 0 ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
          bn ? 'কাজে লেগেছে' : 'Helpful',
          () => onRate(1),
          on: rating > 0,
        ),
        _icon(
          'bad',
          rating < 0 ? Icons.thumb_down_rounded : Icons.thumb_down_outlined,
          bn ? 'কাজে লাগেনি' : 'Not helpful',
          () => onRate(-1),
          on: rating < 0,
        ),
      ],
    ],
  );
}

/// Reads answers aloud with the phone's own voice.
class AssistantSpeaker {
  FlutterTts? _tts;

  /// False when the phone has no voice for the language.
  Future<bool> speak(
    String text, {
    required bool bengali,
    required void Function() onDone,
  }) async {
    final FlutterTts tts = _tts ??= FlutterTts();
    for (final String lang
        in bengali
            ? const <String>['bn-BD', 'bn-IN']
            : const <String>['en-US', 'en-GB']) {
      if (await tts.isLanguageAvailable(lang) == true) {
        await tts.setLanguage(lang);
        tts
          ..setCompletionHandler(onDone)
          ..setCancelHandler(onDone)
          ..setErrorHandler((_) => onDone());
        await tts.speak(text.replaceAll('**', ''));
        return true;
      }
    }
    return false;
  }

  Future<void> stop() async => _tts?.stop();
}
