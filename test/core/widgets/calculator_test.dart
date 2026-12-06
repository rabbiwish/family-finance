import 'package:family_finance/core/widgets/calculator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('evaluateExpression', () {
    test('basic operators and precedence', () {
      expect(evaluateExpression('2+3×4'), 14);
      expect(evaluateExpression('10-4÷2'), 8);
      expect(evaluateExpression('(2+3)*4'), 20);
      expect(evaluateExpression('2x5'), 10);
    });
    test('decimals, commas and Bengali digits', () {
      expect(evaluateExpression('১,০০০+২৫০.৫'), 1250.5);
      expect(evaluateExpression('1.5×2'), 3);
    });
    test('invalid input returns null', () {
      expect(evaluateExpression(''), isNull);
      expect(evaluateExpression('2+'), isNull);
      expect(evaluateExpression('5÷0'), isNull);
      expect(evaluateExpression('(2+3'), isNull);
      expect(evaluateExpression('abc'), isNull);
    });
    test('unary minus', () {
      expect(evaluateExpression('-5+8'), 3);
    });
  });

  test('formatCalculatorResult trims and rounds', () {
    expect(formatCalculatorResult(12), '12');
    expect(formatCalculatorResult(12.5), '12.5');
    expect(formatCalculatorResult(10 / 3), '3.33');
    expect(formatCalculatorResult(0.1 + 0.2), '0.3');
  });
}
