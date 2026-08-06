class CalculatorParser {
  /// Evaluates a simple mathematical expression containing +, -, *, /, and parentheses.
  /// Returns null if the expression is invalid or empty.
  static double? evaluate(String input) {
    // Remove currency symbols, commas, and spaces
    String clean = input
        .replaceAll('₹', '')
        .replaceAll(',', '')
        .replaceAll(' ', '')
        .trim();
    if (clean.isEmpty) return null;

    // If it's a simple number, parse it directly to avoid parser overhead
    final simpleNumber = double.tryParse(clean);
    if (simpleNumber != null) {
      return simpleNumber;
    }

    try {
      return _parseExpression(clean);
    } catch (_) {
      return null;
    }
  }

  static double _parseExpression(String str) {
    int pos = -1;
    int ch = -1;

    void nextChar() {
      pos++;
      ch = (pos < str.length) ? str.codeUnitAt(pos) : -1;
    }

    bool eat(int charToEat) {
      while (ch == 32) { // Space
        nextChar();
      }
      if (ch == charToEat) {
        nextChar();
        return true;
      }
      return false;
    }

    late double Function() parseExpression;
    late double Function() parseTerm;
    late double Function() parseFactor;

    parseExpression = () {
      double x = parseTerm();
      for (;;) {
        if (eat(43)) { // +
          x += parseTerm();
        } else if (eat(45)) { // -
          x -= parseTerm();
        } else {
          return x;
        }
      }
    };

    parseTerm = () {
      double x = parseFactor();
      for (;;) {
        if (eat(42)) { // *
          x *= parseFactor();
        } else if (eat(47)) { // /
          double divisor = parseFactor();
          if (divisor == 0) throw Exception('Division by zero');
          x /= divisor;
        } else {
          return x;
        }
      }
    };

    parseFactor = () {
      if (eat(43)) return parseFactor(); // Unary +
      if (eat(45)) return -parseFactor(); // Unary -

      double x = 0;
      int startPos = pos;
      if (eat(40)) { // (
        x = parseExpression();
        eat(41); // )
      } else if ((ch >= 48 && ch <= 57) || ch == 46) { // Numbers and decimals
        while ((ch >= 48 && ch <= 57) || ch == 46) {
          nextChar();
        }
        x = double.parse(str.substring(startPos, pos));
      } else {
        throw Exception('Unexpected character');
      }
      return x;
    };

    nextChar();
    double result = parseExpression();
    if (pos < str.length) {
      throw Exception('Unexpected character at end');
    }
    return result;
  }
}
