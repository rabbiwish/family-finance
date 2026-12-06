import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../supabase/supabase_client_provider.dart';

/// Safely evaluates a simple arithmetic [expression] with `+ - × ÷ ( )` and
/// decimals. Accepts Bengali digits, `x`/`*` for multiply, `/` for divide and
/// ignores spaces and thousands commas. Returns `null` when the expression is
/// incomplete, malformed or divides by zero.
double? evaluateExpression(String expression) {
  final String normalized = expression
      .replaceAllMapped(RegExp('[০-৯]'), (Match m) {
        return String.fromCharCode(0x30 + (m[0]!.codeUnitAt(0) - 0x09E6));
      })
      .replaceAll(RegExp(r'[\s,]'), '')
      .replaceAll('×', '*')
      .replaceAll('x', '*')
      .replaceAll('X', '*')
      .replaceAll('÷', '/')
      .replaceAll('−', '-')
      .replaceAll('–', '-');
  if (normalized.isEmpty) {
    return null;
  }
  final _ExprParser parser = _ExprParser(normalized);
  final double? value = parser.parse();
  if (value == null || value.isNaN || value.isInfinite) {
    return null;
  }
  return value;
}

/// Formats a calculator [value] as a plain amount ("12", "12.5", "12.34")
/// rounded to two decimals, suitable for a money text field.
String formatCalculatorResult(double value) {
  final double rounded = (value * 100).roundToDouble() / 100;
  String text = rounded.toStringAsFixed(2);
  if (text.contains('.')) {
    text = text.replaceFirst(RegExp(r'0+$'), '');
    text = text.replaceFirst(RegExp(r'\.$'), '');
  }
  return text == '-0' ? '0' : text;
}

class _ExprParser {
  _ExprParser(this._s);

  final String _s;
  int _i = 0;
  bool _failed = false;

  double? parse() {
    final double v = _expr();
    if (_failed || _i != _s.length) {
      return null;
    }
    return v;
  }

  double _expr() {
    double v = _term();
    while (!_failed && _i < _s.length && (_s[_i] == '+' || _s[_i] == '-')) {
      final String op = _s[_i++];
      final double r = _term();
      v = op == '+' ? v + r : v - r;
    }
    return v;
  }

  double _term() {
    double v = _factor();
    while (!_failed && _i < _s.length && (_s[_i] == '*' || _s[_i] == '/')) {
      final String op = _s[_i++];
      final double r = _factor();
      if (op == '*') {
        v *= r;
      } else if (r == 0) {
        _failed = true;
        return 0;
      } else {
        v /= r;
      }
    }
    return v;
  }

  double _factor() {
    if (_i >= _s.length) {
      _failed = true;
      return 0;
    }
    final String c = _s[_i];
    if (c == '-') {
      _i++;
      return -_factor();
    }
    if (c == '+') {
      _i++;
      return _factor();
    }
    if (c == '(') {
      _i++;
      final double v = _expr();
      if (_failed || _i >= _s.length || _s[_i] != ')') {
        _failed = true;
        return 0;
      }
      _i++;
      return v;
    }
    final int start = _i;
    while (_i < _s.length && (_isDigit(_s[_i]) || _s[_i] == '.')) {
      _i++;
    }
    final double? v = double.tryParse(_s.substring(start, _i));
    if (v == null) {
      _failed = true;
      return 0;
    }
    return v;
  }

  static bool _isDigit(String c) =>
      c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39;
}

/// Calculator icon button meant as the `suffixIcon` of a money field. Opens a
/// calculator sheet seeded with the field's text and writes the result back.
class CalculatorButton extends StatelessWidget {
  const CalculatorButton({
    super.key,
    required this.controller,
    this.onApplied,
  });

  final TextEditingController controller;

  /// Called after the result was written into [controller].
  final VoidCallback? onApplied;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: const Key('calculator_button'),
      tooltip: 'Calculator',
      icon: const Icon(Icons.calculate_outlined),
      onPressed: () async {
        final String? result = await showCalculatorSheet(
          context,
          initial: controller.text,
        );
        if (result == null) {
          return;
        }
        controller.value = TextEditingValue(
          text: result,
          selection: TextSelection.collapsed(offset: result.length),
        );
        onApplied?.call();
      },
    );
  }
}

/// Opens the calculator. Returns the plain amount string, or `null` if closed.
Future<String?> showCalculatorSheet(
  BuildContext context, {
  String initial = '',
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (BuildContext _) => _CalculatorSheet(initial: initial),
  );
}

class _CalculatorSheet extends ConsumerStatefulWidget {
  const _CalculatorSheet({required this.initial});

  final String initial;

  @override
  ConsumerState<_CalculatorSheet> createState() => _CalculatorSheetState();
}

class _CalculatorSheetState extends ConsumerState<_CalculatorSheet> {
  late String _expr;

  @override
  void initState() {
    super.initState();
    _expr = widget.initial
        .replaceAllMapped(RegExp('[০-৯]'), (Match m) {
          return String.fromCharCode(0x30 + (m[0]!.codeUnitAt(0) - 0x09E6));
        })
        .replaceAll(RegExp(r'[\s,]'), '');
  }

  void _press(String key) {
    HapticFeedback.selectionClick();
    setState(() {
      switch (key) {
        case 'C':
          _expr = '';
        case '⌫':
          if (_expr.isNotEmpty) {
            _expr = _expr.substring(0, _expr.length - 1);
          }
        case '=':
          final double? v = evaluateExpression(_expr);
          if (v != null) {
            _expr = formatCalculatorResult(v);
          }
        case '+' || '−' || '×' || '÷':
          if (_expr.isEmpty) {
            if (key == '−') {
              _expr = '-';
            }
          } else if ('+−×÷'.contains(_expr[_expr.length - 1])) {
            _expr = _expr.substring(0, _expr.length - 1) + key;
          } else {
            _expr += key;
          }
        default:
          _expr += key;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool bn = ref.watch(appLocaleProvider) == AppLocale.bn;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final double? value = evaluateExpression(_expr);
    final bool hasOperator = RegExp(r'[+−×÷()]').hasMatch(_expr) ||
        RegExp(r'.-').hasMatch(_expr);
    final bool valid = value != null && value >= 0;
    final String preview = value == null
        ? (bn ? 'অসম্পূর্ণ হিসাব' : 'Incomplete expression')
        : (value < 0
            ? (bn ? 'ঋণাত্মক সংখ্যা চলবে না' : 'Amount cannot be negative')
            : '= ${formatCalculatorResult(value)}');

    const List<List<String>> rows = <List<String>>[
      <String>['C', '(', ')', '⌫'],
      <String>['7', '8', '9', '÷'],
      <String>['4', '5', '6', '×'],
      <String>['1', '2', '3', '−'],
      <String>['0', '.', '=', '+'],
    ];

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              bn ? 'ক্যালকুলেটর' : 'Calculator',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            Container(
              key: const Key('calculator_display'),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Text(
                    _expr.isEmpty ? '0' : _expr,
                    textAlign: TextAlign.end,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _expr.isEmpty || !hasOperator && valid
                        ? ' '
                        : preview,
                    key: const Key('calculator_preview'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: valid ? scheme.primary : scheme.error,
                        ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            for (final List<String> row in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: <Widget>[
                    for (final String k in row)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: _KeyButton(
                            label: k,
                            onTap: () => _press(k),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            FilledButton(
              key: const Key('calculator_use_button'),
              onPressed: valid
                  ? () => Navigator.of(context).pop(
                        formatCalculatorResult(value),
                      )
                  : null,
              child: Text(bn ? 'এই পরিমাণ ব্যবহার করুন' : 'Use this amount'),
            ),
          ],
        ),
      ),
    );
  }
}

class _KeyButton extends StatelessWidget {
  const _KeyButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool isOp = '+−×÷='.contains(label);
    final bool isAction = label == 'C' || label == '⌫';
    return SizedBox(
      height: 52,
      child: Material(
        color: isOp
            ? scheme.primaryContainer
            : (isAction
                ? scheme.errorContainer
                : scheme.surfaceContainerHigh),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: Key('calc_key_$label'),
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Center(
            child: Text(
              label,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ),
      ),
    );
  }
}
