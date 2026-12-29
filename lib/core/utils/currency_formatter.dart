import 'package:flutter/services.dart';

String formatIndianNumber(String raw) {
  final cleaned = raw.replaceAll(RegExp(r'[^0-9.]'), '');
  if (cleaned.isEmpty) return '';
  final parts = cleaned.split('.');
  final intPart = parts[0];
  String grouped = intPart;
  if (intPart.length > 3) {
    final last3 = intPart.substring(intPart.length - 3);
    final rest = intPart.substring(0, intPart.length - 3);
    final restGrouped = rest.replaceAllMapped(
      RegExp(r'(\d+?)(?=(\d{2})+(?!\d))'),
      (Match m) => '${m[1]},',
    );
    grouped = '$restGrouped,$last3';
  }
  if (parts.length > 1) {
    return '$grouped.${parts[1]}';
  }
  return grouped;
}

class IndianNumberInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final formatted = formatIndianNumber(newValue.text);
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

extension CurrencyFormatter on num {
  String toIndianRupee() {
    final sign = this < 0 ? '-' : '';
    final absVal = abs();
    final str = absVal.toStringAsFixed(0);
    String result = str;
    if (str.length > 3) {
      // Group last 3 digits, then groups of 2 for Indian Lakhs/Crores grouping
      final last3 = str.substring(str.length - 3);
      final rest = str.substring(0, str.length - 3);
      final restGrouped = rest.replaceAllMapped(
        RegExp(r'(\d+?)(?=(\d{2})+(?!\d))'),
        (Match m) => '${m[1]},',
      );
      result = '$restGrouped,$last3';
    }
    return '$sign₹$result';
  }
}
