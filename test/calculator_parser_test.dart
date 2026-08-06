import 'package:flutter_test/flutter_test.dart';
import 'package:my_personal_tracker/core/utils/calculator_parser.dart';

void main() {
  group('CalculatorParser Tests', () {
    test('Simple numbers', () {
      expect(CalculatorParser.evaluate('500'), 500.0);
      expect(CalculatorParser.evaluate(' 25.5 '), 25.5);
      expect(CalculatorParser.evaluate('₹1,200.50'), 1200.50);
    });

    test('Addition & Subtraction', () {
      expect(CalculatorParser.evaluate('500 + 300'), 800.0);
      expect(CalculatorParser.evaluate('1000 - 450.50'), 549.50);
      expect(CalculatorParser.evaluate('100 + 200 - 50'), 250.0);
    });

    test('Multiplication & Division', () {
      expect(CalculatorParser.evaluate('100 * 3'), 300.0);
      expect(CalculatorParser.evaluate('1200 / 4'), 300.0);
      expect(CalculatorParser.evaluate('2.5 * 4'), 10.0);
    });

    test('Precedence & Parentheses', () {
      expect(CalculatorParser.evaluate('100 + 200 * 3'), 700.0);
      expect(CalculatorParser.evaluate('(100 + 200) * 3'), 900.0);
      expect(CalculatorParser.evaluate('1000 / (2 + 3) * 2'), 400.0);
    });

    test('Unary operators', () {
      expect(CalculatorParser.evaluate('-500 + 300'), -200.0);
      expect(CalculatorParser.evaluate('+100 * -2'), -200.0);
    });

    test('Invalid expressions', () {
      expect(CalculatorParser.evaluate('abc'), null);
      expect(CalculatorParser.evaluate('500 + '), null);
      expect(CalculatorParser.evaluate('1200 / 0'), null); // division by zero
    });
  });
}
