import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import 'package:isar/isar.dart';
import 'package:file_picker/file_picker.dart' as fp;
import '../../services/receipt_ocr_service.dart';
import '../../../../core/theme.dart';
import 'convert_to_emi_dialog.dart';
import '../../../../core/database_service.dart';
import '../../../../core/providers.dart';
import '../../../../core/utils/category_utils.dart';
import 'package:my_personal_tracker/features/expenses/models/transaction_model.dart';
import 'package:my_personal_tracker/features/cards_loans/models/card_loan_models.dart';
import 'package:my_personal_tracker/features/investments/models/holding_model.dart';
import '../../../../ui/settings/widgets/bank_account_card.dart';

import '../../../../core/utils/calculator_parser.dart';

class SplitPersonDraft {
  int? selectedLoanId;
  final friendController = TextEditingController();
  final amountController = TextEditingController();

  SplitPersonDraft({int? loanId, String name = '', String amount = ''}) {
    selectedLoanId = loanId;
    friendController.text = name;
    amountController.text = amount;
  }

  void dispose() {
    friendController.dispose();
    amountController.dispose();
  }
}

class TransactionFormController {
  final amountController = TextEditingController();
  final descriptionController = TextEditingController();
  String selectedType = 'expense';
  String selectedCategory = 'Other';
  String selectedAccount = 'Cash';
  String selectedToAccount = 'Cash';
  String? selectedReceiptPath;

  // Payback details
  bool isPayback = false;
  final paybackContactController = TextEditingController();
  DateTime paybackDate = DateTime.now().add(const Duration(days: 30));
  int? selectedDebtId;

  // Split details
  bool isSplit = false;
  List<SplitPersonDraft> splitPeople = [SplitPersonDraft()];

  // Refund details
  bool isRefund = false;
  int? selectedRefundTxId;
  Transaction? selectedRefundTx;

  // Investment details
  bool isCreatingNewInvestment = false;
  String selectedInvestmentName = '';
  final newInvestmentNameController = TextEditingController();
  String newInvestmentAssetType = 'stock';

  void dispose() {
    amountController.dispose();
    descriptionController.dispose();
    paybackContactController.dispose();
    newInvestmentNameController.dispose();
    for (final p in splitPeople) {
      p.dispose();
    }
  }

  void reset({
    double? amount,
    String? description,
    String? type,
    String? category,
    String? account,
    String? toAccount,
    String? receiptPath,
  }) {
    amountController.text = amount != null ? amount.toStringAsFixed(0) : '';
    descriptionController.text = description ?? '';
    selectedType = type ?? 'expense';
    selectedCategory = category ?? 'Other';
    selectedAccount = account ?? 'Cash';
    selectedToAccount = toAccount ?? 'Cash';
    selectedReceiptPath = receiptPath;
    isPayback = false;
    paybackContactController.clear();
    paybackDate = DateTime.now().add(const Duration(days: 30));
    selectedDebtId = null;
    isRefund = false;
    selectedRefundTxId = null;
    selectedRefundTx = null;
    isSplit = false;
    for (final p in splitPeople) {
      p.dispose();
    }
    splitPeople = [SplitPersonDraft()];
    isCreatingNewInvestment = false;
    selectedInvestmentName = '';
    newInvestmentNameController.clear();
    newInvestmentAssetType = 'stock';
  }

  Future<Transaction> buildAndSaveTransaction({
    required WidgetRef ref,
    required DateTime timestamp,
    Transaction? existingTransaction,
    String? fallbackSource,
    String? parserSource,
    String? rawMessage,
  }) async {
    final double amount = CalculatorParser.evaluate(amountController.text) ?? 
        double.tryParse(amountController.text) ?? 0.0;
    final desc = descriptionController.text.trim();
    final category = selectedCategory;

    // Handle investments saving
    if (category == 'Investment') {
      final name = isCreatingNewInvestment ? newInvestmentNameController.text.trim() : selectedInvestmentName;
      if (name.isNotEmpty) {
        final existingInvestments = ref.read(holdingsProvider).valueOrNull ?? [];
        Holding? targetHolding;
        for (final h in existingInvestments) {
          if (h.name.toLowerCase() == name.toLowerCase()) {
            targetHolding = h;
            break;
          }
        }
        if (targetHolding == null) {
          targetHolding = Holding()
            ..name = name
            ..symbol = name.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toUpperCase()
            ..assetType = newInvestmentAssetType
            ..broker = 'manual'
            ..quantity = 0.0
            ..buyAvgPrice = 0.0
            ..currentPrice = 0.0;
        }

        if (targetHolding.assetType == 'stable') {
          targetHolding.quantity += amount;
          targetHolding.buyAvgPrice = 1.0;
          targetHolding.currentPrice = 1.0;
        } else {
          final double oldCost = targetHolding.buyAvgPrice * targetHolding.quantity;
          final double newCost = oldCost + amount;
          targetHolding.quantity += 1.0;
          targetHolding.buyAvgPrice = targetHolding.quantity > 0 ? newCost / targetHolding.quantity : 0.0;
          if (targetHolding.currentPrice == 0.0) {
            targetHolding.currentPrice = targetHolding.buyAvgPrice;
          }
        }
        targetHolding.lastUpdated = DateTime.now();
        await ref.read(databaseServiceProvider).saveHolding(targetHolding);
        await ref.read(holdingsProvider.notifier).loadHoldings();
      }
    }

    final tx = existingTransaction ?? Transaction();
    tx.amount = amount;
    tx.description = desc;
    tx.category = category;
    tx.timestamp = timestamp;
    if (existingTransaction == null) {
      tx.source = fallbackSource ?? 'manual';
    }
    tx.transactionType = selectedType;
    tx.isRefund = selectedType == 'income' && isRefund;
    tx.linkedParentTxId = (selectedType == 'income' && isRefund) ? selectedRefundTxId : null;
    tx.receiptPath = selectedReceiptPath;
    tx.parserSource = parserSource;
    tx.rawMessage = rawMessage;

    if (selectedType == 'transfer') {
      tx.accountName = selectedAccount;
      if (selectedToAccount.startsWith('card:')) {
        tx.cardId = selectedToAccount.substring(5);
      } else if (selectedToAccount.startsWith('bank:')) {
        tx.cardId = selectedToAccount;
      } else {
        tx.cardId = null;
      }
    } else {
      if (selectedAccount.startsWith('card:')) {
        tx.cardId = selectedAccount.substring(5);
        tx.accountName = 'Credit Card';
      } else {
        tx.cardId = null;
        tx.accountName = selectedAccount;
      }
    }

    // Handle Loan updates
    if (selectedType == 'income') {
      if (isPayback) {
        final contact = paybackContactController.text.trim();
        if (contact.isNotEmpty) {
          final allLoans = ref.read(loansProvider).valueOrNull ?? [];
          if (selectedDebtId != null) {
            tx.linkedLoanId = selectedDebtId;
            // Update payback date if changed
            try {
              final target = allLoans.firstWhere((l) => l.id == selectedDebtId);
              if (target.paybackDate != paybackDate) {
                target.paybackDate = paybackDate;
                await ref.read(loansProvider.notifier).addLoan(target);
              }
            } catch (_) {}
          } else {
            final loan = Loan()
              ..contactName = contact
              ..isLent = false
              ..amount = amount
              ..remainingBalance = amount
              ..startDate = DateTime.now()
              ..paybackDate = paybackDate
              ..interestRate = 0.0
              ..compoundInterval = 'none'
              ..emiAmount = 0.0
              ..isCompleted = false
              ..linkedTransactionId = -1; // Sentinel
            final savedId = await ref.read(loansProvider.notifier).addLoan(loan);
            tx.linkedLoanId = savedId;
          }
        }
      } else {
        tx.linkedLoanId = selectedDebtId;
      }
    }

    // Handle Split Expenses
    if ((selectedType == 'expense' || selectedType == 'transfer') && isSplit) {
      tx.isSplit = true;
      final List<TransactionSplitDetail> details = [];
      for (final p in splitPeople) {
        final friend = p.friendController.text.trim();
        final splitAmount = CalculatorParser.evaluate(p.amountController.text) ?? 
            double.tryParse(p.amountController.text) ?? 0.0;
        if (splitAmount > 0 && friend.isNotEmpty) {
          details.add(
            TransactionSplitDetail()
              ..friendName = friend
              ..amount = splitAmount
              ..category = category
              ..description = desc
          );
        }
      }
      tx.splitDetails = details;
      tx.linkedLoanId = null;
    } else {
      tx.isSplit = false;
      tx.splitDetails = [];
    }

    // Handle Loan updates
    if ((selectedType == 'expense' || selectedType == 'transfer') && !isSplit) {
      tx.linkedLoanId = selectedDebtId;
    }

    if (existingTransaction == null) {
      await ref.read(transactionsProvider.notifier).addTransaction(tx);
    } else {
      await ref.read(transactionsProvider.notifier).updateTransaction(tx);
    }

    return tx;
  }
}

class _AccountLogoThumb extends StatefulWidget {
  final String assetPath;
  final Widget placeholder;
  final BoxFit fit;
  final double width;
  final double height;

  const _AccountLogoThumb({
    required this.assetPath,
    required this.placeholder,
    required this.fit,
    required this.width,
    required this.height,
  });

  @override
  State<_AccountLogoThumb> createState() => _AccountLogoThumbState();
}

class _AccountLogoThumbState extends State<_AccountLogoThumb> {
  late final Future<void> _loadFuture;

  @override
  void initState() {
    super.initState();
    _loadFuture = _precache();
  }

  Future<void> _precache() async {
    if (widget.assetPath.toLowerCase().endsWith('.svg')) {
      final loader = SvgAssetLoader(widget.assetPath);
      await svg.cache.putIfAbsent(
        loader.cacheKey(null),
        () => loader.loadBytes(null),
      );
    } else {
      await precacheImage(AssetImage(widget.assetPath), context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _loadFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return widget.placeholder;
        }

        if (widget.assetPath.toLowerCase().endsWith('.svg')) {
          return SvgPicture.asset(
            widget.assetPath,
            width: widget.width,
            height: widget.height,
            fit: widget.fit,
          );
        }

        return Image.asset(
          widget.assetPath,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
        );
      },
    );
  }
}

class TransactionFormFields extends ConsumerWidget {
  final TransactionFormController controller;

  String? _getExpressionPreview(String text) {
    if (text.isEmpty) return null;
    if (!text.contains(RegExp(r'[\+\-\*/]'))) return null;
    final val = CalculatorParser.evaluate(text);
    if (val != null) {
      return '= ₹${val.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '')}';
    }
    return 'Invalid expression';
  }

  void _showInteractiveCalculator(
    BuildContext context,
    TextEditingController targetController, {
    String? defaultValue,
    VoidCallback? onCompleted,
  }) {
    String input = targetController.text.trim();
    if (input.isEmpty || input == '0') {
      input = defaultValue ?? '0';
    }

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            final preview = CalculatorParser.evaluate(input)?.toStringAsFixed(0) ?? '';

            void append(String char) {
              setState(() {
                if (input == '0' && !'+-*/.'.contains(char)) {
                  input = char;
                } else {
                  input += char;
                }
              });
            }

            void backspace() {
              setState(() {
                if (input.isNotEmpty) {
                  input = input.substring(0, input.length - 1);
                }
                if (input.isEmpty) {
                  input = '0';
                }
              });
            }

            void clear() {
              setState(() {
                input = '0';
              });
            }

            void evaluate() {
              final val = CalculatorParser.evaluate(input);
              if (val != null) {
                setState(() {
                  input = val.toStringAsFixed(0);
                });
              }
            }

            Widget buildButton(String label, {Color? color, VoidCallback? onTap}) {
              return Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onTap ?? () => append(label),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.03),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white.withOpacity(0.05)),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: color ?? Colors.white,
                      ),
                    ),
                  ),
                ),
              );
            }

            return Dialog(
              backgroundColor: Colors.transparent,
              child: GlassBlur(
                borderRadius: 20,
                child: Container(
                  width: 300,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.obsidianSurface.withOpacity(0.85),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.glassBorder),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Split Calculator',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: AppColors.neonTeal,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 20),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onPressed: () => Navigator.pop(context),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.3),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.glassBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              reverse: true,
                              child: Text(
                                input,
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              preview.isNotEmpty ? '= ₹$preview' : '',
                              style: const TextStyle(
                                fontSize: 13,
                                color: AppColors.neonEmerald,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      GridView.count(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisCount: 4,
                        mainAxisSpacing: 6,
                        crossAxisSpacing: 6,
                        childAspectRatio: 1.2,
                        children: [
                          buildButton('C', color: Colors.redAccent, onTap: clear),
                          buildButton('⌫', color: Colors.orangeAccent, onTap: backspace),
                          buildButton('/', color: AppColors.neonTeal),
                          buildButton('*', color: AppColors.neonTeal),

                          buildButton('7'),
                          buildButton('8'),
                          buildButton('9'),
                          buildButton('-', color: AppColors.neonTeal),

                          buildButton('4'),
                          buildButton('5'),
                          buildButton('6'),
                          buildButton('+', color: AppColors.neonTeal),

                          buildButton('1'),
                          buildButton('2'),
                          buildButton('3'),
                          buildButton('=', color: AppColors.neonEmerald, onTap: evaluate),

                          buildButton('0'),
                          buildButton('.'),
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () => Navigator.pop(context),
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: Colors.white.withOpacity(0.05),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: Colors.white.withOpacity(0.05)),
                                ),
                                child: const Text(
                                  'Exit',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white70,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () {
                                final finalVal = CalculatorParser.evaluate(input) ??
                                    double.tryParse(input) ??
                                    0.0;
                                targetController.text = finalVal.toStringAsFixed(0);
                                if (onCompleted != null) onCompleted();
                                Navigator.pop(context);
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                alignment: Alignment.center,
                                decoration: const BoxDecoration(
                                  color: AppColors.neonEmerald,
                                  borderRadius: BorderRadius.all(Radius.circular(12)),
                                ),
                                child: const Text(
                                  'Done',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.black,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showSelectRefundExpenseDialog(BuildContext context, WidgetRef ref) {
    final allTxs = ref.read(transactionsProvider).valueOrNull ?? [];
    final expenseTxs = allTxs.where((tx) => !tx.isDeleted && tx.transactionType == 'expense').toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

    // Calculate existing refunds for each expense
    final Map<int, double> existingRefundMap = {};
    for (final tx in allTxs) {
      if (!tx.isDeleted && tx.transactionType == 'income' && tx.isRefund && tx.linkedParentTxId != null) {
        existingRefundMap[tx.linkedParentTxId!] =
            (existingRefundMap[tx.linkedParentTxId!] ?? 0.0) + tx.amount;
      }
    }

    final searchCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final query = searchCtrl.text.trim().toLowerCase();
            final filtered = expenseTxs.where((tx) {
              if (query.isEmpty) return true;
              return tx.description.toLowerCase().contains(query) ||
                  tx.category.toLowerCase().contains(query) ||
                  tx.amount.toString().contains(query);
            }).toList();

            return GlassBlur(
              borderRadius: 24,
              child: Container(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.8,
                ),
                color: AppColors.obsidianSurface.withOpacity(0.95),
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Select Original Expense',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: AppColors.neonTeal,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Choose which expense transaction this refund is reversing.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: searchCtrl,
                      decoration: InputDecoration(
                        hintText: 'Search by merchant, category, or amount...',
                        prefixIcon: const Icon(Icons.search_rounded, color: AppColors.neonTeal),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        filled: true,
                        fillColor: Colors.white.withOpacity(0.04),
                      ),
                      onChanged: (_) => setModalState(() {}),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: filtered.isEmpty
                          ? const Center(
                              child: Text(
                                'No expense transactions found',
                                style: TextStyle(color: AppColors.textMuted),
                              ),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (context, index) => const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final tx = filtered[index];
                                final refundedSoFar = existingRefundMap[tx.id] ?? 0.0;
                                final remaining = (tx.amount - refundedSoFar).clamp(0.0, double.infinity);
                                final isSelected = controller.selectedRefundTxId == tx.id;

                                return Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: () {
                                      controller.selectedRefundTxId = tx.id;
                                      controller.selectedRefundTx = tx;
                                      controller.isRefund = true;
                                      if (controller.amountController.text.isEmpty ||
                                          controller.amountController.text == '0') {
                                        controller.amountController.text =
                                            remaining > 0 ? remaining.toStringAsFixed(0) : tx.amount.toStringAsFixed(0);
                                      }
                                      if (controller.descriptionController.text.isEmpty) {
                                        controller.descriptionController.text =
                                            'Refund: ${tx.description.isNotEmpty ? tx.description : tx.category}';
                                      }
                                      onStateChanged();
                                      Navigator.pop(ctx);
                                    },
                                    borderRadius: BorderRadius.circular(14),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? AppColors.neonTeal.withOpacity(0.12)
                                            : Colors.white.withOpacity(0.03),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: isSelected
                                              ? AppColors.neonTeal.withOpacity(0.5)
                                              : Colors.white.withOpacity(0.06),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.all(8),
                                            decoration: BoxDecoration(
                                              color: CategoryUtils.getCategoryColor(
                                                tx.category,
                                                AppColors.neonTeal,
                                              ).withOpacity(0.15),
                                              shape: BoxShape.circle,
                                            ),
                                            child: Icon(
                                              CategoryUtils.getCategoryIcon(tx.category),
                                              color: CategoryUtils.getCategoryColor(
                                                tx.category,
                                                AppColors.neonTeal,
                                              ),
                                              size: 20,
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  tx.description.isNotEmpty ? tx.description : tx.category,
                                                  style: const TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.bold,
                                                    color: Colors.white,
                                                  ),
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  '${tx.category} • ${DateFormat('dd MMM yyyy').format(tx.timestamp)}',
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    color: AppColors.textSecondary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Column(
                                            crossAxisAlignment: CrossAxisAlignment.end,
                                            children: [
                                              Text(
                                                '₹${tx.amount.toStringAsFixed(0)}',
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.bold,
                                                  color: Colors.white,
                                                ),
                                              ),
                                              if (refundedSoFar > 0) ...[
                                                const SizedBox(height: 2),
                                                Text(
                                                  'Refunded: ₹${refundedSoFar.toStringAsFixed(0)}',
                                                  style: const TextStyle(
                                                    fontSize: 10,
                                                    color: AppColors.neonTeal,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  final VoidCallback onStateChanged;
  final List<String> expenseCategories;
  final List<String> incomeCategories;
  final List<String> transferCategories;

  const TransactionFormFields({
    super.key,
    required this.controller,
    required this.onStateChanged,
    required this.expenseCategories,
    required this.incomeCategories,
    required this.transferCategories,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cardsState = ref.watch(creditCardsProvider);
    final bankAccountsState = ref.watch(bankAccountsProvider);
    final loansState = ref.watch(loansProvider);
    final holdingsState = ref.watch(holdingsProvider);

    if (cardsState.isLoading ||
        bankAccountsState.isLoading ||
        loansState.isLoading ||
        holdingsState.isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: CircularProgressIndicator(color: AppColors.neonTeal),
        ),
      );
    }

    final existingInvestments = holdingsState.valueOrNull ?? [];
    final activeCards = cardsState.valueOrNull ?? [];
    final activeBanks = bankAccountsState.valueOrNull ?? [];
    final activeLoans = loansState.valueOrNull ?? [];
    final List<String> currentCats = List<String>.from(
      controller.selectedType == 'expense'
          ? expenseCategories
          : (controller.selectedType == 'income'
              ? incomeCategories
              : transferCategories),
    );

    if (!currentCats.contains(controller.selectedCategory)) {
      if (currentCats.contains('Other')) {
        controller.selectedCategory = 'Other';
      } else if (currentCats.isNotEmpty) {
        controller.selectedCategory = currentCats.first;
      } else {
        controller.selectedCategory = '';
      }
    }

    if (controller.selectedCategory == 'Investment') {
      if (controller.selectedInvestmentName.isEmpty &&
          existingInvestments.isNotEmpty &&
          !controller.isCreatingNewInvestment) {
        controller.selectedInvestmentName = existingInvestments.first.name;
        if (controller.descriptionController.text.isEmpty) {
          controller.descriptionController.text = controller.selectedInvestmentName;
        }
      } else if (existingInvestments.isEmpty) {
        controller.isCreatingNewInvestment = true;
      }
    }

        List<DropdownMenuItem<String>> buildDropdownItems(String valueToVerify) {
          final List<DropdownMenuItem<String>> menu = [
            DropdownMenuItem(
              value: 'Cash',
              child: Row(
                children: [
                  const Icon(Icons.wallet_rounded, color: AppColors.neonEmerald, size: 18),
                  const SizedBox(width: 8),
                  const Text('Cash'),
                ],
              ),
            ),
          ];

          for (final acc in activeBanks) {
            final logoPath = acc.logoAsset.isNotEmpty
                ? 'assets/bank_logos/${acc.logoAsset}'
                : '';
            final logoWidget = logoPath.isEmpty
                ? const Icon(Icons.account_balance_rounded, color: Colors.white70, size: 18)
                : _AccountLogoThumb(
                    assetPath: logoPath,
                    width: 18,
                    height: 18,
                    fit: BoxFit.contain,
                    placeholder: const Icon(
                      Icons.account_balance_rounded,
                      color: Colors.white70,
                      size: 18,
                    ),
                  );
            menu.add(
              DropdownMenuItem(
                value: 'bank:${acc.id}',
                child: Row(
                  children: [
                    logoWidget,
                    const SizedBox(width: 8),
                    Expanded(child: Text('${acc.bankName} (..${acc.last4})', overflow: TextOverflow.ellipsis, maxLines: 1)),
                  ],
                ),
              ),
            );
          }

          for (final card in activeCards) {
            final imagePath = card.imageUrl.isNotEmpty
                ? 'assets/credit_card_images/${card.imageUrl}'
                : '';
            final cardVisual = imagePath.isEmpty
                ? const Icon(Icons.credit_card_rounded, color: Colors.blueAccent, size: 18)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: _AccountLogoThumb(
                      assetPath: imagePath,
                      width: 20,
                      height: 14,
                      fit: BoxFit.cover,
                      placeholder: Container(
                        width: 20,
                        height: 14,
                        decoration: BoxDecoration(
                          color: Colors.grey,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: const Icon(
                          Icons.credit_card_rounded,
                          color: Colors.white,
                          size: 10,
                        ),
                      ),
                    ),
                  );

            menu.add(
              DropdownMenuItem(
                value: 'card:${card.id}',
                child: Row(
                  children: [
                    cardVisual,
                    const SizedBox(width: 8),
                    Expanded(child: Text('${card.cardName} (..${card.last4})', overflow: TextOverflow.ellipsis, maxLines: 1)),
                  ],
                ),
              ),
            );
          }

          if (!menu.any((item) => item.value == valueToVerify)) {
            menu.add(
              DropdownMenuItem(
                value: valueToVerify,
                child: Row(
                  children: [
                    const Icon(Icons.help_outline_rounded, color: Colors.redAccent, size: 18),
                    const SizedBox(width: 8),
                    Text('Unknown Account ($valueToVerify)'),
                  ],
                ),
              ),
            );
          }

          return menu;
        }

    return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Type Switcher
            DropdownButtonFormField<String>(
              value: controller.selectedType,
              decoration: const InputDecoration(
                labelText: 'Type',
                border: OutlineInputBorder(),
              ),
              dropdownColor: AppColors.obsidianSurface,
              items: const [
                DropdownMenuItem(value: 'expense', child: Text('Expense')),
                DropdownMenuItem(value: 'income', child: Text('Income')),
                DropdownMenuItem(value: 'transfer', child: Text('Transfer')),
              ],
              onChanged: (val) {
                if (val != null) {
                  controller.selectedType = val;
                  onStateChanged();
                }
              },
            ),
            const SizedBox(height: 12),

            // Amount
            TextField(
              controller: controller.amountController,
              decoration: InputDecoration(
                labelText: 'Amount (INR)',
                prefixText: '₹ ',
                helperText: _getExpressionPreview(controller.amountController.text),
                border: const OutlineInputBorder(),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (controller.selectedReceiptPath != null)
                      IconButton(
                        icon: const Icon(Icons.auto_awesome_rounded, color: AppColors.neonTeal, size: 18),
                        tooltip: 'Scan receipt with OCR',
                        onPressed: () async {
                          final ocrResult = await ReceiptOcrService.parseReceipt(controller.selectedReceiptPath!);
                          if (ocrResult != null) {
                            if (ocrResult.amount != null) {
                              controller.amountController.text = ocrResult.amount!.toStringAsFixed(0);
                            }
                            onStateChanged();
                          }
                        },
                      ),
                    IconButton(
                      icon: const Icon(Icons.calculate_rounded, color: AppColors.neonTeal, size: 18),
                      tooltip: 'Calculator',
                      onPressed: () {
                        _showInteractiveCalculator(context, controller.amountController, onCompleted: onStateChanged);
                      },
                    ),
                  ],
                ),
              ),
              keyboardType: TextInputType.text,
              onChanged: (val) {
                onStateChanged();
              },
            ),
            const SizedBox(height: 12),

            // Description
            TextField(
              controller: controller.descriptionController,
              decoration: InputDecoration(
                labelText: 'Description',
                hintText: 'e.g. Croma Store',
                border: const OutlineInputBorder(),
                suffixIcon: controller.selectedReceiptPath != null
                    ? IconButton(
                        icon: const Icon(Icons.auto_awesome_rounded, color: AppColors.neonTeal, size: 18),
                        tooltip: 'Scan receipt with OCR',
                        onPressed: () async {
                          final ocrResult = await ReceiptOcrService.parseReceipt(controller.selectedReceiptPath!);
                          if (ocrResult != null) {
                            if (ocrResult.merchant != null) {
                              controller.descriptionController.text = ocrResult.merchant!;
                            }
                            onStateChanged();
                          }
                        },
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 12),

            // Category Dropdown
            DropdownButtonFormField<String>(
              value: controller.selectedCategory,
              decoration: const InputDecoration(
                labelText: 'Category',
                border: OutlineInputBorder(),
              ),
              dropdownColor: AppColors.obsidianSurface,
              isExpanded: true,
              items: currentCats.map((cat) {
                final icon = CategoryUtils.getCategoryIcon(cat);
                final color = CategoryUtils.getCategoryColor(cat, AppColors.textSecondary);
                return DropdownMenuItem(
                  value: cat,
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: color.withOpacity(0.15),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(icon, color: color, size: 16),
                      ),
                      const SizedBox(width: 10),
                      Text(cat),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (val) {
                if (val != null) {
                  controller.selectedCategory = val;
                  if (val == 'Investment') {
                    if (existingInvestments.isNotEmpty) {
                      controller.isCreatingNewInvestment = false;
                      controller.selectedInvestmentName = existingInvestments.first.name;
                      controller.descriptionController.text = controller.selectedInvestmentName;
                    } else {
                      controller.isCreatingNewInvestment = true;
                    }
                  }
                  onStateChanged();
                }
              },
            ),
            const SizedBox(height: 12),

            // Investment fields
            if (controller.selectedCategory == 'Investment') ...[
              DropdownButtonFormField<String>(
                value: controller.isCreatingNewInvestment ? '__new__' : (controller.selectedInvestmentName.isEmpty && existingInvestments.isNotEmpty ? existingInvestments.first.name : controller.selectedInvestmentName),
                decoration: const InputDecoration(
                  labelText: 'Select Investment Account',
                  border: OutlineInputBorder(),
                ),
                dropdownColor: AppColors.obsidianSurface,
                items: [
                  ...existingInvestments.map((h) => DropdownMenuItem(
                        value: h.name,
                        child: Text('${h.name} (${h.assetType.toUpperCase()})'),
                      )),
                  const DropdownMenuItem(
                    value: '__new__',
                    child: Text('+ Create New Investment...', style: TextStyle(color: AppColors.neonTeal, fontWeight: FontWeight.bold)),
                  ),
                ],
                onChanged: (val) {
                  if (val == '__new__') {
                    controller.isCreatingNewInvestment = true;
                    controller.selectedInvestmentName = '';
                  } else {
                    controller.isCreatingNewInvestment = false;
                    controller.selectedInvestmentName = val!;
                    controller.descriptionController.text = val;
                  }
                  onStateChanged();
                },
              ),
              if (controller.isCreatingNewInvestment) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: controller.newInvestmentNameController,
                  decoration: const InputDecoration(
                    labelText: 'New Investment Name',
                    hintText: 'e.g. HDFC Liquid Fund',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (val) {
                    controller.descriptionController.text = val;
                    onStateChanged();
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: controller.newInvestmentAssetType,
                  decoration: const InputDecoration(
                    labelText: 'Investment Type',
                    border: OutlineInputBorder(),
                  ),
                  dropdownColor: AppColors.obsidianSurface,
                  items: const [
                    DropdownMenuItem(value: 'stock', child: Text('Stock')),
                    DropdownMenuItem(value: 'mutual_fund', child: Text('Mutual Fund')),
                    DropdownMenuItem(value: 'stable', child: Text('Stable')),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      controller.newInvestmentAssetType = val;
                      onStateChanged();
                    }
                  },
                ),
              ],
              const SizedBox(height: 12),
            ],

            // Account selectors
            if (controller.selectedType == 'transfer') ...[
              DropdownButtonFormField<String>(
                value: controller.selectedAccount,
                decoration: const InputDecoration(
                  labelText: 'From Account (Source)',
                  border: OutlineInputBorder(),
                ),
                dropdownColor: AppColors.obsidianSurface,
                isExpanded: true,
                items: buildDropdownItems(controller.selectedAccount),
                onChanged: (val) {
                  if (val != null) {
                    controller.selectedAccount = val;
                    onStateChanged();
                  }
                },
              ),
              if (controller.selectedCategory != 'Investment') ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: controller.selectedToAccount,
                  decoration: const InputDecoration(
                    labelText: 'To Account (Destination)',
                    border: OutlineInputBorder(),
                  ),
                  dropdownColor: AppColors.obsidianSurface,
                  isExpanded: true,
                  items: buildDropdownItems(controller.selectedToAccount),
                  onChanged: (val) {
                    if (val != null) {
                      controller.selectedToAccount = val;
                      onStateChanged();
                    }
                  },
                ),
              ],
            ] else if (controller.selectedCategory != 'Investment') ...[
              DropdownButtonFormField<String>(
                value: controller.selectedAccount,
                decoration: const InputDecoration(
                  labelText: 'Account / Card',
                  border: OutlineInputBorder(),
                ),
                dropdownColor: AppColors.obsidianSurface,
                  isExpanded: true,
                  items: buildDropdownItems(controller.selectedAccount),
                  onChanged: (val) {
                    if (val != null) {
                      controller.selectedAccount = val;
                      onStateChanged();
                    }
                  },
                ),
              ],
            const SizedBox(height: 12),

            // Payback or Refund Toggle for Income
            if (controller.selectedType == 'income') ...[
              // Refund Toggle
              if (!controller.isPayback) ...[
                CheckboxListTile(
                  title: const Text('Link as Refund?'),
                  subtitle: const Text(
                    'Link to an original expense to calculate utilized amount in reports',
                    style: TextStyle(
                      fontSize: 10,
                      fontStyle: FontStyle.italic,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  value: controller.isRefund,
                  activeColor: AppColors.neonTeal,
                  contentPadding: EdgeInsets.zero,
                  onChanged: (val) {
                    if (val != null) {
                      controller.isRefund = val;
                      if (!val) {
                        controller.selectedRefundTxId = null;
                        controller.selectedRefundTx = null;
                      } else if (controller.selectedRefundTx == null) {
                        _showSelectRefundExpenseDialog(context, ref);
                      }
                      onStateChanged();
                    }
                  },
                ),
                if (controller.isRefund) ...[
                  const SizedBox(height: 6),
                  if (controller.selectedRefundTx != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.neonTeal.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.neonTeal.withOpacity(0.3)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: CategoryUtils.getCategoryColor(
                                controller.selectedRefundTx!.category,
                                AppColors.neonTeal,
                              ).withOpacity(0.2),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              CategoryUtils.getCategoryIcon(controller.selectedRefundTx!.category),
                              color: CategoryUtils.getCategoryColor(
                                controller.selectedRefundTx!.category,
                                AppColors.neonTeal,
                              ),
                              size: 18,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  controller.selectedRefundTx!.description.isNotEmpty
                                      ? controller.selectedRefundTx!.description
                                      : 'Expense Transaction',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${controller.selectedRefundTx!.category} • ₹${controller.selectedRefundTx!.amount.toStringAsFixed(0)} • ${DateFormat('dd MMM yyyy').format(controller.selectedRefundTx!.timestamp)}',
                                  style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.swap_horiz_rounded, color: AppColors.neonTeal, size: 20),
                            tooltip: 'Change linked expense',
                            onPressed: () => _showSelectRefundExpenseDialog(context, ref),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, color: Colors.redAccent, size: 18),
                            tooltip: 'Remove link',
                            onPressed: () {
                              controller.selectedRefundTxId = null;
                              controller.selectedRefundTx = null;
                              controller.isRefund = false;
                              onStateChanged();
                            },
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.neonTeal,
                        side: const BorderSide(color: AppColors.neonTeal),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      ),
                      icon: const Icon(Icons.link_rounded, size: 18),
                      label: const Text('Select Expense Transaction to Refund'),
                      onPressed: () => _showSelectRefundExpenseDialog(context, ref),
                    ),
                  ],
                  const SizedBox(height: 8),
                ],
              ],

              // Payback Toggle
              if (!controller.isRefund) ...[
                CheckboxListTile(
                  title: const Text('Is this a borrowed loan to payback?'),
                  subtitle: const Text(
                    '(Creates a debt entry in the ledger)',
                    style: TextStyle(
                      fontSize: 10,
                      fontStyle: FontStyle.italic,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  value: controller.isPayback,
                  activeColor: AppColors.neonEmerald,
                  contentPadding: EdgeInsets.zero,
                  onChanged: (val) {
                    if (val != null) {
                      controller.isPayback = val;
                      if (val) {
                        controller.paybackContactController.text = controller.descriptionController.text;
                      }
                      onStateChanged();
                    }
                  },
                ),
                if (controller.isPayback) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int?>(
                    value: controller.selectedDebtId,
                    decoration: const InputDecoration(
                      labelText: 'Link to existing friend ledger?',
                      border: OutlineInputBorder(),
                    ),
                    dropdownColor: AppColors.obsidianSurface,
                    isExpanded: true,
                    items: () {
                      final items = [
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text('Create New Ledger Entry...'),
                        ),
                        ...activeLoans
                            .where((l) => !l.isCompleted)
                            .map((l) => DropdownMenuItem<int?>(
                                  value: l.id,
                                  child: Text(l.isLent
                                      ? '${l.contactName} (Debt: -₹${l.remainingBalance.toStringAsFixed(0)})'
                                      : '${l.contactName} (Debt: ₹${l.remainingBalance.toStringAsFixed(0)})'),
                                )),
                      ];
                      if (controller.selectedDebtId != null && !items.any((item) => item.value == controller.selectedDebtId)) {
                        try {
                          final l = activeLoans.firstWhere((loan) => loan.id == controller.selectedDebtId);
                          items.add(DropdownMenuItem<int?>(
                            value: l.id,
                            child: Text(l.isLent
                                ? '${l.contactName} (Debt: -₹${l.remainingBalance.toStringAsFixed(0)})'
                                : '${l.contactName} (Debt: ₹${l.remainingBalance.toStringAsFixed(0)})'),
                          ));
                        } catch (_) {}
                      }
                      return items;
                    }(),
                    onChanged: (val) {
                      controller.selectedDebtId = val;
                      if (val != null) {
                        final chosen = activeLoans.firstWhere((l) => l.id == val);
                        controller.paybackContactController.text = chosen.contactName;
                      } else {
                        controller.paybackContactController.clear();
                      }
                      onStateChanged();
                    },
                  ),
                  if (controller.selectedDebtId == null) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: controller.paybackContactController,
                      decoration: const InputDecoration(
                        labelText: 'Contact / Lender Name',
                        hintText: 'e.g. Papa',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  InkWell(
                    onTap: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: controller.paybackDate,
                        firstDate: DateTime.now(),
                        lastDate: DateTime.now().add(const Duration(days: 3650)),
                      );
                      if (d != null) {
                        controller.paybackDate = d;
                        onStateChanged();
                      }
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Expected Payback Date',
                        border: OutlineInputBorder(),
                      ),
                      child: Text(DateFormat('dd MMMM yyyy').format(controller.paybackDate)),
                    ),
                  ),
                ],
              ],
            ],

            // Repayment fields for Expense, Transfer, or Income (if not payback and not refund)
            if ((controller.selectedType == 'expense' ||
                controller.selectedType == 'transfer' ||
                (controller.selectedType == 'income' && !controller.isPayback && !controller.isRefund)) && !controller.isSplit) ...[
              if (activeLoans.isNotEmpty) ...[
                DropdownButtonFormField<int?>(
                  value: controller.selectedDebtId,
                  decoration: const InputDecoration(
                    labelText: 'Link to existing loan or debt?',
                    border: OutlineInputBorder(),
                  ),
                  dropdownColor: AppColors.obsidianSurface,
                  isExpanded: true,
                  hint: const Text('None / Select Debt'),
                  items: () {
                    final items = [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('No, regular transaction'),
                      ),
                      ...activeLoans
                          .where((l) => !l.isCompleted)
                          .map((l) => DropdownMenuItem<int?>(
                                value: l.id,
                                child: Text(l.isLent
                                    ? '${l.contactName} (Lent: ₹${l.remainingBalance.toStringAsFixed(0)})'
                                    : '${l.contactName} (Debt: ₹${l.remainingBalance.toStringAsFixed(0)})'),
                              )),
                    ];
                    if (controller.selectedDebtId != null && !items.any((item) => item.value == controller.selectedDebtId)) {
                      try {
                        final l = activeLoans.firstWhere((loan) => loan.id == controller.selectedDebtId);
                        items.add(DropdownMenuItem<int?>(
                          value: l.id,
                          child: Text(l.isLent
                              ? '${l.contactName} (Lent: ₹${l.remainingBalance.toStringAsFixed(0)})'
                              : '${l.contactName} (Debt: ₹${l.remainingBalance.toStringAsFixed(0)})'),
                        ));
                      } catch (_) {}
                    }
                    return items.cast<DropdownMenuItem<int?>>();
                  }(),
                  onChanged: (val) {
                    controller.selectedDebtId = val;
                    onStateChanged();
                  },
                ),
              ],
            ],

            // Split toggle and fields (only for expense type)
            if (controller.selectedType == 'expense') ...[
              const SizedBox(height: 12),
              CheckboxListTile(
                title: const Text(
                  'Split Expense?',
                  style: TextStyle(fontSize: 14),
                ),
                subtitle: const Text(
                  'Split bills with friends/contacts',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
                value: controller.isSplit,
                activeColor: AppColors.neonTeal,
                contentPadding: EdgeInsets.zero,
                onChanged: (val) {
                  if (val != null) {
                    controller.isSplit = val;
                    onStateChanged();
                  }
                },
              ),
              if (controller.isSplit) ...[
                const SizedBox(height: 8),
                // Split Calculator Summary & Actions
                Builder(
                  builder: (context) {
                    final totalAmount = CalculatorParser.evaluate(controller.amountController.text) ??
                        double.tryParse(controller.amountController.text) ??
                        0.0;
                    double friendsSum = 0.0;
                    for (final p in controller.splitPeople) {
                      friendsSum += CalculatorParser.evaluate(p.amountController.text) ??
                          double.tryParse(p.amountController.text) ??
                          0.0;
                    }
                    final userShare = totalAmount - friendsSum;

                    return Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: AppColors.neonTeal.withOpacity(0.05),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.neonTeal.withOpacity(0.15)),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Split Summary',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: AppColors.neonTeal,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Total: ₹${totalAmount.toStringAsFixed(0)} | Friends: ₹${friendsSum.toStringAsFixed(0)}',
                                    style: const TextStyle(fontSize: 10, color: AppColors.textSecondary),
                                  ),
                                ],
                              ),
                              TextButton.icon(
                                onPressed: () {
                                  if (totalAmount > 0) {
                                    final count = controller.splitPeople.length + 1;
                                    final share = totalAmount / count;
                                    final shareText = share.toStringAsFixed(0);
                                    for (final p in controller.splitPeople) {
                                      p.amountController.text = shareText;
                                    }
                                    onStateChanged();
                                  }
                                },
                                icon: const Icon(Icons.calculate_rounded, size: 14, color: AppColors.neonTeal),
                                label: const Text(
                                  'Split Equally',
                                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppColors.neonTeal),
                                ),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                              ),
                            ],
                          ),
                          const Divider(color: AppColors.glassBorder, height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Your Share:',
                                style: TextStyle(fontSize: 11, color: Colors.white70),
                              ),
                              Text(
                                '₹${userShare.toStringAsFixed(0)}',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: userShare < 0
                                      ? Colors.redAccent
                                      : AppColors.neonEmerald,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
                ...List.generate(controller.splitPeople.length, (index) {
                  final person = controller.splitPeople[index];
                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.02),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.glassBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Person ${index + 1}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: AppColors.neonTeal,
                              ),
                            ),
                            if (controller.splitPeople.length > 1)
                              IconButton(
                                icon: const Icon(Icons.delete_rounded, color: Colors.redAccent, size: 18),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                onPressed: () {
                                  controller.splitPeople.removeAt(index);
                                  person.dispose();
                                  onStateChanged();
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<int?>(
                          value: person.selectedLoanId,
                          decoration: const InputDecoration(
                            labelText: 'Link to existing friend ledger?',
                            border: OutlineInputBorder(),
                          ),
                          dropdownColor: AppColors.obsidianSurface,
                          isExpanded: true,
                          items: () {
                            final items = [
                              const DropdownMenuItem<int?>(
                                value: null,
                                child: Text('Create New Ledger Entry...'),
                              ),
                              ...activeLoans
                                  .where((l) => !l.isCompleted)
                                  .map((l) => DropdownMenuItem<int?>(
                                        value: l.id,
                                        child: Text(l.isLent
                                            ? '${l.contactName} (Owed: ₹${l.remainingBalance.toStringAsFixed(0)})'
                                            : '${l.contactName} (Owed: -₹${l.remainingBalance.toStringAsFixed(0)})'),
                                      )),
                            ];
                            if (person.selectedLoanId != null && !items.any((item) => item.value == person.selectedLoanId)) {
                              try {
                                final l = activeLoans.firstWhere((loan) => loan.id == person.selectedLoanId);
                                items.add(DropdownMenuItem<int?>(
                                  value: l.id,
                                  child: Text(l.isLent
                                      ? '${l.contactName} (Owed: ₹${l.remainingBalance.toStringAsFixed(0)})'
                                      : '${l.contactName} (Owed: -₹${l.remainingBalance.toStringAsFixed(0)})'),
                                ));
                              } catch (_) {}
                            }
                            return items;
                          }(),
                          onChanged: (val) {
                            person.selectedLoanId = val;
                            if (val != null) {
                              final chosen = activeLoans.firstWhere((l) => l.id == val);
                              person.friendController.text = chosen.contactName;
                            } else {
                              person.friendController.clear();
                            }
                            onStateChanged();
                          },
                        ),
                        if (person.selectedLoanId == null) ...[
                          const SizedBox(height: 8),
                          TextField(
                            controller: person.friendController,
                            decoration: const InputDecoration(
                              labelText: 'Friend Name',
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (_) => onStateChanged(),
                          ),
                        ],
                        const SizedBox(height: 8),
                        TextField(
                          controller: person.amountController,
                          decoration: InputDecoration(
                            labelText: 'Owed Amount',
                            prefixText: '₹ ',
                            helperText: _getExpressionPreview(person.amountController.text),
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              icon: const Icon(Icons.calculate_rounded, color: AppColors.neonTeal, size: 18),
                              tooltip: 'Calculator',
                              onPressed: () {
                                final totalAmount = CalculatorParser.evaluate(controller.amountController.text) ??
                                    double.tryParse(controller.amountController.text) ??
                                    0.0;
                                final defaultValue = totalAmount > 0 ? totalAmount.toStringAsFixed(0) : '0';
                                _showInteractiveCalculator(
                                  context,
                                  person.amountController,
                                  defaultValue: defaultValue,
                                  onCompleted: onStateChanged,
                                );
                              },
                            ),
                          ),
                          keyboardType: TextInputType.text,
                          onChanged: (val) {
                            onStateChanged();
                          },
                        ),
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 4),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.neonTeal,
                    side: const BorderSide(color: AppColors.glassBorder),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add Person'),
                  onPressed: () {
                    controller.splitPeople.add(SplitPersonDraft());
                    onStateChanged();
                  },
                ),
              ],
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.neonTeal,
                      side: const BorderSide(color: AppColors.glassBorder),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    icon: const Icon(Icons.receipt_long_rounded),
                    label: Text(
                      controller.selectedReceiptPath != null
                          ? 'Receipt Attached'
                          : 'Attach Receipt',
                    ),
                    onPressed: () async {
                      final result = await fp.FilePicker.pickFiles(
                        type: fp.FileType.image,
                      );
                      if (result != null && result.files.single.path != null) {
                        final path = result.files.single.path!;
                        controller.selectedReceiptPath = path;
                        
                        // Parse OCR details from receipt
                        final ocrResult = await ReceiptOcrService.parseReceipt(path);
                        if (ocrResult != null) {
                          if (ocrResult.amount != null && controller.amountController.text.isEmpty) {
                            controller.amountController.text = ocrResult.amount!.toStringAsFixed(0);
                          }
                          if (ocrResult.merchant != null && controller.descriptionController.text.isEmpty) {
                            controller.descriptionController.text = ocrResult.merchant!;
                          }
                        }
                        onStateChanged();
                      }
                    },
                  ),
                ),
                if (controller.selectedReceiptPath != null) ...[
                  const SizedBox(width: 10),
                  IconButton(
                    icon: const Icon(Icons.clear_rounded, color: Colors.redAccent),
                    onPressed: () {
                      controller.selectedReceiptPath = null;
                      onStateChanged();
                    },
                  ),
                ],
              ],
            ),
            if (controller.selectedReceiptPath != null) ...[
              const SizedBox(height: 10),
              Container(
                height: 120,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.glassBorder),
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.file(
                  File(controller.selectedReceiptPath!),
                  fit: BoxFit.cover,
                  width: double.infinity,
                ),
              ),
            ],
          ],
        );
  }
}

// Dialog helper to add or edit a transaction
Future<void> showTransactionEntryDialog(
  BuildContext context,
  WidgetRef ref, {
  Transaction? existingTransaction,
}) async {
  final controller = TransactionFormController();
  final prefs = await SharedPreferences.getInstance();
  final expenseCategories = List<String>.from(
    prefs.getStringList('categories_expense') ??
        const [
          'Food',
          'Shopping',
          'Bills',
          'Entertainment',
          'Travel',
          'Health',
          'Education',
          'Payback',
          'Other',
        ],
  );
  final incomeCategories = List<String>.from(
    prefs.getStringList('categories_income') ??
        const [
          'Salary',
          'Investment',
          'Family Money transfer',
          'Friend money transfer',
          'Due Amount',
          'Other',
        ],
  );
  final transferCategories = List<String>.from(
    prefs.getStringList('categories_transfer') ??
        const [
          'Internal transfer',
          'Credit card payment',
          'Investment',
          'Other',
        ],
  );

  if (existingTransaction != null) {
    String account = 'Cash';
    if (existingTransaction.cardId != null) {
      account = 'card:${existingTransaction.cardId}';
    } else {
      account = existingTransaction.accountName ?? 'Cash';
    }

    String toAccount = 'Cash';
    if (existingTransaction.transactionType == 'transfer') {
      if (existingTransaction.cardId != null) {
        if (existingTransaction.cardId!.startsWith('bank:')) {
          toAccount = existingTransaction.cardId!;
        } else {
          toAccount = 'card:${existingTransaction.cardId}';
        }
      }
    }

    controller.reset(
      amount: existingTransaction.amount,
      description: existingTransaction.description,
      type: existingTransaction.transactionType,
      category: existingTransaction.category,
      account: account,
      toAccount: toAccount,
      receiptPath: existingTransaction.receiptPath,
    );

    // Repopulate loan link
    if (existingTransaction.isSplit) {
      controller.isSplit = true;
      for (final p in controller.splitPeople) {
        p.dispose();
      }
      controller.splitPeople = [];
      final allLoans = ref.read(loansProvider).valueOrNull ?? [];
      for (final detail in existingTransaction.splitDetails) {
        final loan = allLoans.firstWhere(
          (l) => l.contactName.trim().toLowerCase() == detail.friendName?.trim().toLowerCase(),
          orElse: () => Loan()..id = -1,
        );
        controller.splitPeople.add(
          SplitPersonDraft(
            loanId: loan.id != -1 ? loan.id : null,
            name: detail.friendName ?? '',
            amount: detail.amount.toStringAsFixed(0),
          ),
        );
      }
      if (controller.splitPeople.isEmpty) {
        controller.splitPeople.add(SplitPersonDraft());
      }
    } else if (existingTransaction.linkedLoanId != null) {
      final allLoans = ref.read(loansProvider).valueOrNull ?? [];
      try {
        final linkedLoan = allLoans.firstWhere((l) => l.id == existingTransaction.linkedLoanId);
        if (existingTransaction.transactionType == 'income') {
          controller.isPayback = true;
          controller.paybackContactController.text = linkedLoan.contactName;
          controller.paybackDate = linkedLoan.paybackDate ?? DateTime.now().add(const Duration(days: 30));
          controller.selectedDebtId = linkedLoan.id;
        } else {
          controller.selectedDebtId = linkedLoan.id;
        }
      } catch (_) {}
    }

    if (existingTransaction.linkedParentTxId != null) {
      controller.isRefund = true;
      controller.selectedRefundTxId = existingTransaction.linkedParentTxId;
      final allTxs = ref.read(transactionsProvider).valueOrNull ?? [];
      controller.selectedRefundTx = allTxs.cast<Transaction?>().firstWhere(
        (t) => t?.id == existingTransaction.linkedParentTxId,
        orElse: () => null,
      );
    }
  }

  DateTime selectedDateTime = existingTransaction?.timestamp ?? DateTime.now();

  showDialog(
    context: context,
    builder: (context) {
      return Consumer(
        builder: (context, ref, child) {
          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 24.0),
            child: SingleChildScrollView(
              child: GlassBlur(
                borderRadius: 24,
                child: Padding(
                  padding: const EdgeInsets.all(20.0),
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            existingTransaction != null ? 'Edit Transaction' : 'New Transaction',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: AppColors.neonTeal,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.date_range_rounded, color: Colors.white70),
                            onPressed: () async {
                              final d = await showDatePicker(
                                context: context,
                                initialDate: selectedDateTime,
                                firstDate: DateTime(2020),
                                lastDate: DateTime.now().add(const Duration(days: 365)),
                              );
                              if (d != null) {
                                final t = await showTimePicker(
                                  context: context,
                                  initialTime: TimeOfDay.fromDateTime(selectedDateTime),
                                );
                                if (t != null) {
                                  setState(() {
                                    selectedDateTime = DateTime(d.year, d.month, d.day, t.hour, t.minute);
                                  });
                                }
                              }
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Date: ${DateFormat('dd MMMM yyyy, hh:mm a').format(selectedDateTime)}',
                        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 16),
                      TransactionFormFields(
                        controller: controller,
                        onStateChanged: () => setState(() {}),
                        expenseCategories: expenseCategories,
                        incomeCategories: incomeCategories,
                        transferCategories: transferCategories,
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
                            ),
                            if (existingTransaction == null)
                              if (existingTransaction != null && existingTransaction.transactionType == 'expense')
                              TextButton.icon(
                                onPressed: () async {
                                  final converted = await ConvertToEmiDialog.show(context, existingTransaction);
                                  if (converted == true && context.mounted) {
                                    Navigator.pop(context);
                                  }
                                },
                                icon: const Icon(Icons.calendar_month_rounded, color: AppColors.neonPurple, size: 18),
                                label: const Text('Convert to EMI', style: TextStyle(color: AppColors.neonPurple)),
                              ),
                            ElevatedButton(
                                onPressed: () async {
                                  final double amount = CalculatorParser.evaluate(controller.amountController.text) ?? 
                                      double.tryParse(controller.amountController.text) ?? 0.0;
                                  final desc = controller.descriptionController.text.trim();
                                  final category = controller.selectedCategory;

                                  if (amount <= 0 || desc.isEmpty || category.isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Please fill all required fields')),
                                    );
                                    return;
                                  }

                                  await controller.buildAndSaveTransaction(
                                    ref: ref,
                                    timestamp: selectedDateTime,
                                    existingTransaction: null,
                                    fallbackSource: 'manual',
                                  );

                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Transaction saved!')),
                                  );

                                  // Reset form, keeping previous state settings like type, category, account
                                  controller.reset(
                                    type: controller.selectedType,
                                    category: controller.selectedCategory,
                                    account: controller.selectedAccount,
                                    toAccount: controller.selectedToAccount,
                                  );

                                  setState(() {});
                                },
                                style: ElevatedButton.styleFrom(backgroundColor: AppColors.neonEmerald),
                                child: const Text('Save & Add Another', style: TextStyle(color: Colors.black)),
                              ),
                            if (existingTransaction != null && existingTransaction.transactionType == 'expense')
                              TextButton.icon(
                                onPressed: () async {
                                  final converted = await ConvertToEmiDialog.show(context, existingTransaction);
                                  if (converted == true && context.mounted) {
                                    Navigator.pop(context);
                                  }
                                },
                                icon: const Icon(Icons.calendar_month_rounded, color: AppColors.neonPurple, size: 18),
                                label: const Text('Convert to EMI', style: TextStyle(color: AppColors.neonPurple)),
                              ),
                            ElevatedButton(
                              onPressed: () async {
                                final double amount = CalculatorParser.evaluate(controller.amountController.text) ?? 
                                    double.tryParse(controller.amountController.text) ?? 0.0;
                                final desc = controller.descriptionController.text.trim();
                                final category = controller.selectedCategory;

                                if (amount <= 0 || desc.isEmpty || category.isEmpty) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Please fill all required fields')),
                                  );
                                  return;
                                }

                                await controller.buildAndSaveTransaction(
                                  ref: ref,
                                  timestamp: selectedDateTime,
                                  existingTransaction: existingTransaction,
                                  fallbackSource: 'manual',
                                );

                                Navigator.pop(context);
                              },
                              style: ElevatedButton.styleFrom(backgroundColor: AppColors.neonTeal),
                              child: Text(existingTransaction != null ? 'Save Changes' : 'Add Transaction', style: const TextStyle(color: Colors.black)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                    },
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

// Dialog helper to show transaction details, with edit & delete capabilities
void showTransactionDetailDialog(BuildContext context, Transaction tx) {
  showDialog(
    context: context,
    builder: (context) {
      return Consumer(
        builder: (context, ref, child) {
          final isIncome = tx.transactionType == 'income';
          final color = CategoryUtils.getCategoryColor(tx.category, AppColors.neonTeal);
          final icon = CategoryUtils.getCategoryIcon(tx.category);

          String displayAccount = tx.accountName ?? 'Cash';
          if (tx.cardId != null && tx.accountName == 'Credit Card') {
            final cardList = ref.read(creditCardsProvider).valueOrNull ?? [];
            try {
              final c = cardList.firstWhere((card) => card.id.toString() == tx.cardId);
              displayAccount = '${c.cardName} (..${c.last4})';
            } catch (_) {
              displayAccount = 'Card ID: ${tx.cardId}';
            }
          } else if (tx.accountName != null && tx.accountName!.startsWith('bank:')) {
            final bankList = ref.read(bankAccountsProvider).valueOrNull ?? [];
            try {
              final bankId = int.tryParse(tx.accountName!.substring(5));
              final b = bankList.firstWhere((acc) => acc.id == bankId);
              displayAccount = '${b.bankName} (..${b.last4})';
            } catch (_) {}
          }

          final loansList = ref.read(loansProvider).valueOrNull ?? [];
          Loan? linkedLoan;
          if (tx.linkedLoanId != null) {
            try {
              linkedLoan = loansList.firstWhere((l) => l.id == tx.linkedLoanId);
            } catch (_) {}
          }

          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 24.0),
            child: SingleChildScrollView(
              child: GlassBlur(
                borderRadius: 24,
                child: Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                    // Header Category Details
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: color.withOpacity(0.15),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(icon, color: color, size: 24),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tx.description,
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                tx.category,
                                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),

                    // Amount Display
                    Center(
                      child: Column(
                        children: [
                          Text(
                            '${isIncome ? '+' : '-'}₹${tx.amount.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontSize: 32,
                              fontWeight: FontWeight.bold,
                              color: isIncome ? AppColors.neonEmerald : Colors.white,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            tx.transactionType.toUpperCase(),
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: isIncome ? AppColors.neonEmerald : AppColors.neonTeal,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    const Divider(color: Colors.white10),
                    const SizedBox(height: 12),

                    // Details Rows
                    _buildDetailRow('Account / Wallet', displayAccount),
                    const SizedBox(height: 10),
                    if (tx.transactionType == 'transfer' && tx.cardId != null) ...[
                      _buildDetailRow('Destination Account', () {
                        if (tx.cardId!.startsWith('bank:')) {
                          final bankList = ref.read(bankAccountsProvider).valueOrNull ?? [];
                          try {
                            final bankId = int.tryParse(tx.cardId!.substring(5));
                            final b = bankList.firstWhere((acc) => acc.id == bankId);
                            return '${b.bankName} (..${b.last4})';
                          } catch (_) {}
                        } else if (tx.cardId!.startsWith('card:')) {
                          final cardList = ref.read(creditCardsProvider).valueOrNull ?? [];
                          try {
                            final cardId = int.tryParse(tx.cardId!.substring(5));
                            final c = cardList.firstWhere((card) => card.id == cardId);
                            return '${c.cardName} (..${c.last4})';
                          } catch (_) {}
                        }
                        return tx.cardId!;
                      }()),
                      const SizedBox(height: 10),
                    ],
                    _buildDetailRow('Date & Time', DateFormat('dd MMMM yyyy, hh:mm a').format(tx.timestamp)),
                    const SizedBox(height: 10),
                    _buildDetailRow('Entry Mode', tx.source?.toUpperCase() ?? 'MANUAL'),
                    if (linkedLoan != null) ...[
                      const SizedBox(height: 10),
                      _buildDetailRow(
                        linkedLoan.isCompleted ? 'Loan Completed' : 'Linked Loan',
                        linkedLoan.contactName,
                      ),
                    ],
                    if (tx.rawMessage != null && tx.rawMessage!.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const Divider(color: Colors.white10),
                      const SizedBox(height: 8),
                      const Text(
                        'Original Message Context:',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        constraints: const BoxConstraints(maxHeight: 120),
                        decoration: BoxDecoration(
                          color: Colors.black26,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white10),
                        ),
                        child: SingleChildScrollView(
                          child: Text(
                            tx.rawMessage!,
                            style: const TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (tx.receiptPath != null && tx.receiptPath!.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const Divider(color: Colors.white10),
                      const SizedBox(height: 8),
                      const Text(
                        'Attached Receipt / Document:',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 6),
                      GestureDetector(
                        onTap: () {
                          showDialog(
                            context: context,
                            builder: (context) => Dialog(
                              backgroundColor: Colors.transparent,
                              child: Stack(
                                alignment: Alignment.topRight,
                                children: [
                                  InteractiveViewer(
                                    maxScale: 5.0,
                                    child: Center(
                                      child: Image.file(
                                        File(tx.receiptPath!),
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 10,
                                    right: 10,
                                    child: CircleAvatar(
                                      backgroundColor: Colors.black54,
                                      child: IconButton(
                                        icon: const Icon(Icons.close_rounded, color: Colors.white),
                                        onPressed: () => Navigator.pop(context),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                        child: Container(
                          height: 140,
                          width: double.infinity,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.white10),
                            image: DecorationImage(
                              image: FileImage(File(tx.receiptPath!)),
                              fit: BoxFit.cover,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.zoom_in_rounded, color: Colors.white, size: 16),
                                SizedBox(width: 6),
                                Text(
                                  'Tap to zoom receipt',
                                  style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),

                    // Actions
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          onPressed: () {
                            showDialog(
                              context: context,
                              builder: (context) {
                                return AlertDialog(
                                  backgroundColor: AppColors.obsidianSurface,
                                  title: const Text('Delete Transaction?'),
                                  content: const Text('Are you sure you want to permanently delete this transaction?'),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(context),
                                      child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
                                    ),
                                    TextButton(
                                      onPressed: () async {
                                        await ref.read(transactionsProvider.notifier).removeTransaction(tx.id);
                                        Navigator.pop(context); // pop confirm
                                        Navigator.pop(context); // pop details
                                      },
                                      child: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
                                    ),
                                  ],
                                );
                              },
                            );
                          },
                          icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                          tooltip: 'Delete Transaction',
                        ),
                        Row(
                          children: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Close', style: TextStyle(color: Colors.white70)),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: () {
                                Navigator.pop(context); // close details dialog
                                showTransactionEntryDialog(context, ref, existingTransaction: tx);
                              },
                              icon: const Icon(Icons.edit_rounded, color: Colors.black, size: 16),
                              label: const Text('Edit', style: TextStyle(color: Colors.black)),
                              style: ElevatedButton.styleFrom(backgroundColor: AppColors.neonTeal),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        },
      );
    },
  );
}

Widget _buildDetailRow(String label, String value) {
  return Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text(label, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          value,
          textAlign: TextAlign.end,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white),
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );
}
