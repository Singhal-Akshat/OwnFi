import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/database_service.dart';
import '../../../../core/providers.dart';
import '../../../../core/theme.dart';
import '../../models/transaction_model.dart';

class ConvertToEmiDialog extends ConsumerStatefulWidget {
  final Transaction transaction;

  const ConvertToEmiDialog({super.key, required this.transaction});

  static Future<bool?> show(BuildContext context, Transaction tx) {
    return showDialog<bool>(
      context: context,
      builder: (_) => ConvertToEmiDialog(transaction: tx),
    );
  }

  @override
  ConsumerState<ConvertToEmiDialog> createState() => _ConvertToEmiDialogState();
}

class _ConvertToEmiDialogState extends ConsumerState<ConvertToEmiDialog> {
  final _tenureController = TextEditingController(text: '6');
  final _rateController = TextEditingController(text: '14.0');
  final _feeController = TextEditingController(text: '199');
  final _gstController = TextEditingController(text: '18.0');
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _applyBankDefaults();
  }

  void _applyBankDefaults() {
    final name = (widget.transaction.accountName ?? '').toLowerCase();
    if (name.contains('hdfc')) {
      _feeController.text = '299';
      _rateController.text = '15.0';
    } else if (name.contains('icici')) {
      _feeController.text = '199';
      _rateController.text = '15.99';
    } else if (name.contains('sbi')) {
      _feeController.text = '199';
      _rateController.text = '15.0';
    } else if (name.contains('axis')) {
      _feeController.text = '199';
      _rateController.text = '15.0';
    } else if (name.contains('kotak')) {
      _feeController.text = '199';
      _rateController.text = '15.0';
    } else if (name.contains('rbl')) {
      _feeController.text = '199';
      _rateController.text = '16.0';
    } else if (name.contains('indusind')) {
      _feeController.text = '249';
      _rateController.text = '15.5';
    }
  }

  @override
  void dispose() {
    _tenureController.dispose();
    _rateController.dispose();
    _feeController.dispose();
    _gstController.dispose();
    super.dispose();
  }

  _EmiBreakdown _calculate() {
    final principal = widget.transaction.amount;
    final tenure = (int.tryParse(_tenureController.text.trim()) ?? 6).clamp(1, 120);
    final annualRate = (double.tryParse(_rateController.text.trim()) ?? 0.0).clamp(0.0, 100.0);
    final processingFee = (double.tryParse(_feeController.text.trim()) ?? 0.0).clamp(0.0, 100000.0);
    final gstRate = (double.tryParse(_gstController.text.trim()) ?? 18.0).clamp(0.0, 50.0);

    final monthlyRate = annualRate / 12.0 / 100.0;
    final double baseEmi;
    if (monthlyRate <= 0) {
      baseEmi = principal / tenure;
    } else {
      final factor = math.pow(1 + monthlyRate, tenure).toDouble();
      baseEmi = principal * monthlyRate * factor / (factor - 1);
    }

    final totalBaseEmi = baseEmi * tenure;
    final totalInterest = (totalBaseEmi - principal).clamp(0.0, double.infinity);
    final avgMonthlyInterest = totalInterest / tenure;
    final monthlyInterestGst = avgMonthlyInterest * (gstRate / 100.0);
    final monthlyPayable = baseEmi + monthlyInterestGst;

    final feeGst = processingFee * (gstRate / 100.0);
    final firstMonthTotal = monthlyPayable + processingFee + feeGst;
    final totalPayable = (monthlyPayable * tenure) + processingFee + feeGst;

    return _EmiBreakdown(
      tenure: tenure,
      baseEmi: baseEmi,
      monthlyInterestGst: monthlyInterestGst,
      monthlyPayable: monthlyPayable,
      processingFee: processingFee,
      feeGst: feeGst,
      firstMonthTotal: firstMonthTotal,
      totalInterest: totalInterest,
      totalPayable: totalPayable,
    );
  }

  Future<void> _convert() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    try {
      final calc = _calculate();
      final db = ref.read(databaseServiceProvider);
      final orig = widget.transaction;
      final baseDesc = orig.description.replaceFirst(RegExp(r'^\[EMI \d+/\d+\]\s*'), '');

      // Update original transaction to Month 1 EMI (+ processing fee & fee GST)
      orig.amount = double.parse(calc.firstMonthTotal.toStringAsFixed(2));
      orig.description = '[EMI 1/${calc.tenure}] $baseDesc';
      await db.saveTransaction(orig);

      // Create remaining N-1 monthly EMI transactions
      for (int m = 2; m <= calc.tenure; m++) {
        final nextDate = DateTime(
          orig.timestamp.year,
          orig.timestamp.month + (m - 1),
          orig.timestamp.day,
          orig.timestamp.hour,
          orig.timestamp.minute,
        );
        final emiTx = Transaction()
          ..amount = double.parse(calc.monthlyPayable.toStringAsFixed(2))
          ..description = '[EMI $m/${calc.tenure}] $baseDesc'
          ..category = orig.category
          ..transactionType = orig.transactionType
          ..accountName = orig.accountName
          ..cardId = orig.cardId
          ..timestamp = nextDate
          ..source = orig.source;
        await db.saveTransaction(emiTx);
      }

      ref.read(transactionsProvider.notifier).loadTransactions();
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final calc = _calculate();

    return AlertDialog(
      backgroundColor: const Color(0xFF1A1F2E),
      title: const Text('Convert to Credit Card EMI', style: TextStyle(color: Colors.white)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Principal: ₹${widget.transaction.amount.toStringAsFixed(2)}',
              style: const TextStyle(color: AppColors.neonTeal, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _tenureController,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Tenure (Months)',
                      labelStyle: TextStyle(color: Colors.white70),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _rateController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Interest (% p.a.)',
                      labelStyle: TextStyle(color: Colors.white70),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _feeController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Processing Fee (₹)',
                      labelStyle: TextStyle(color: Colors.white70),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _gstController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'GST (%)',
                      labelStyle: TextStyle(color: Colors.white70),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _row('Monthly EMI (Principal + Int.)', '₹${calc.baseEmi.toStringAsFixed(2)}'),
                  _row('Monthly GST on Interest', '₹${calc.monthlyInterestGst.toStringAsFixed(2)}'),
                  const Divider(color: Colors.white12),
                  _row('Exact Monthly Payable', '₹${calc.monthlyPayable.toStringAsFixed(2)}', bold: true),
                  _row('1st Month (incl. Fee + GST)', '₹${calc.firstMonthTotal.toStringAsFixed(2)}'),
                  _row('Total Interest', '₹${calc.totalInterest.toStringAsFixed(2)}'),
                  _row('Total Payable (${calc.tenure}m)', '₹${calc.totalPayable.toStringAsFixed(2)}'),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _isSaving ? null : _convert,
          style: ElevatedButton.styleFrom(backgroundColor: AppColors.neonTeal),
          child: Text(
            _isSaving ? 'Converting...' : 'Split into ${calc.tenure} EMIs',
            style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }

  Widget _row(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
          Text(value, style: TextStyle(color: bold ? AppColors.neonEmerald : Colors.white, fontSize: 12, fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
        ],
      ),
    );
  }
}

class _EmiBreakdown {
  final int tenure;
  final double baseEmi;
  final double monthlyInterestGst;
  final double monthlyPayable;
  final double processingFee;
  final double feeGst;
  final double firstMonthTotal;
  final double totalInterest;
  final double totalPayable;

  const _EmiBreakdown({
    required this.tenure,
    required this.baseEmi,
    required this.monthlyInterestGst,
    required this.monthlyPayable,
    required this.processingFee,
    required this.feeGst,
    required this.firstMonthTotal,
    required this.totalInterest,
    required this.totalPayable,
  });
}
