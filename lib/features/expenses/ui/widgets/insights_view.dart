import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../../../core/theme.dart';
import '../../../../core/providers.dart';
import '../../../../core/utils/category_utils.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../models/budget_model.dart';
import '../../models/transaction_model.dart';
import 'transaction_dialogs.dart';

class InsightsView extends ConsumerStatefulWidget {
  const InsightsView({super.key});

  @override
  ConsumerState<InsightsView> createState() => _InsightsViewState();
}

class _InsightsViewState extends ConsumerState<InsightsView> {
  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  int _activeChartIndex = 0; // 0 = Category Distribution, 1 = Cash Flow
  String _selectedType = 'expense'; // 'expense', 'income', 'transfer'

  static const List<String> _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Month Selector Card
        _buildMonthSelector(),
        const SizedBox(height: 16),

        // Sub-Tab Switcher (Category Allocation vs Cash Flow)
        _buildChartSubTabs(),
        const SizedBox(height: 20),

        // Active Chart Section
        Expanded(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: _activeChartIndex == 0
                ? _buildCategoryDistributionSection()
                : _buildCashFlowSection(),
          ),
        ),
      ],
    );
  }

  void _showCategoryTransactionsBottomSheet(BuildContext context, String categoryName, List<Transaction> transactions) {
    final allTxs = ref.read(transactionsProvider).valueOrNull ?? [];
    final Map<int, double> refundMap = {};
    for (final tx in allTxs) {
      if (!tx.isDeleted && tx.transactionType == 'income' && tx.isRefund && tx.linkedParentTxId != null) {
        refundMap[tx.linkedParentTxId!] = (refundMap[tx.linkedParentTxId!] ?? 0.0) + tx.amount;
      }
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return GlassBlur(
          borderRadius: 24,
          child: Container(
            color: Colors.black.withOpacity(0.5),
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.75,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Drag Handle
                const SizedBox(height: 12),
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

                // Title Section
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: CategoryUtils.getCategoryColor(categoryName, AppColors.neonTeal).withOpacity(0.1),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          CategoryUtils.getCategoryIcon(categoryName),
                          color: CategoryUtils.getCategoryColor(categoryName, AppColors.neonTeal),
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              categoryName,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${_months[_selectedMonth.month - 1]} ${_selectedMonth.year} • ${transactions.length} items',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        transactions.fold<double>(0.0, (sum, tx) {
                          double amount = tx.amount;
                          if (tx.isSplit) {
                            final lentAmount = tx.splitDetails.fold<double>(0.0, (s, detail) => s + detail.amount);
                            amount = (amount - lentAmount).clamp(0.0, double.infinity);
                          }
                          if (_selectedType == 'expense') {
                            final refundAmt = refundMap[tx.id] ?? 0.0;
                            amount = (amount - refundAmt).clamp(0.0, double.infinity);
                          }
                          return sum + amount;
                        }).toIndianRupee(),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Divider(color: AppColors.glassBorder, height: 1),

                // Transactions List
                Expanded(
                  child: transactions.isEmpty
                      ? const Center(
                          child: Text(
                            'No transactions found',
                            style: TextStyle(color: AppColors.textMuted),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(20),
                          itemCount: transactions.length,
                          separatorBuilder: (context, index) => const SizedBox(height: 12),
                          itemBuilder: (context, index) {
                            final tx = transactions[index];
                            double amount = tx.amount;
                            if (tx.isSplit) {
                              final lentAmount = tx.splitDetails.fold<double>(0.0, (s, detail) => s + detail.amount);
                              amount = (amount - lentAmount).clamp(0.0, double.infinity);
                            }
                            final refundAmt = (_selectedType == 'expense') ? (refundMap[tx.id] ?? 0.0) : 0.0;
                            final netAmount = (amount - refundAmt).clamp(0.0, double.infinity);
                            final isRefunded = refundAmt > 0;

                            final formattedAmt = '${tx.transactionType == 'income' ? '+' : '-'}₹${netAmount.toStringAsFixed(0)}';
                            final dateStr = '${tx.timestamp.day} ${_months[tx.timestamp.month - 1].substring(0, 3)}';

                            return Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () {
                                  Navigator.pop(context); // Close bottom sheet first
                                  showTransactionDetailDialog(context, tx);
                                },
                                borderRadius: BorderRadius.circular(16),
                                child: GlassBlur(
                                  borderRadius: 16,
                                  useBlur: false,
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                                    title: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            tx.description,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                        ),
                                        if (tx.isSplit) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: AppColors.neonTeal.withOpacity(0.15),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: const Text(
                                              'Split (My share)',
                                              style: TextStyle(
                                                color: AppColors.neonTeal,
                                                fontSize: 9,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                        if (isRefunded) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: netAmount == 0
                                                  ? AppColors.neonEmerald.withOpacity(0.15)
                                                  : Colors.amberAccent.withOpacity(0.15),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              netAmount == 0
                                                  ? 'Fully Refunded'
                                                  : 'Partial Refund (Net: ₹${netAmount.toStringAsFixed(0)})',
                                              style: TextStyle(
                                                color: netAmount == 0 ? AppColors.neonEmerald : Colors.amberAccent,
                                                fontSize: 9,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    subtitle: Text(
                                      '${tx.category} • $dateStr',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                    trailing: Text(
                                      formattedAmt,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        color: tx.transactionType == 'income'
                                            ? AppColors.neonEmerald
                                            : (netAmount == 0 ? AppColors.textMuted : Colors.white),
                                      ),
                                    ),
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
  }

  Widget _buildMonthSelector() {
    final now = DateTime.now();
    final isCurrentMonth = _selectedMonth.year == now.year && _selectedMonth.month == now.month;

    return GlassBlur(
      borderRadius: 16,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left_rounded, color: AppColors.neonTeal, size: 28),
              onPressed: () {
                setState(() {
                  _selectedMonth = DateTime(_selectedMonth.year, _selectedMonth.month - 1);
                });
              },
            ),
            Text(
              '${_months[_selectedMonth.month - 1]} ${_selectedMonth.year}',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.white,
                letterSpacing: 0.5,
              ),
            ),
            IconButton(
              icon: Icon(
                Icons.chevron_right_rounded,
                color: isCurrentMonth ? AppColors.textMuted : AppColors.neonTeal,
                size: 28,
              ),
              onPressed: isCurrentMonth
                  ? null
                  : () {
                      setState(() {
                        _selectedMonth = DateTime(_selectedMonth.year, _selectedMonth.month + 1);
                      });
                    },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChartSubTabs() {
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.glassBorder, width: 0.8),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _activeChartIndex = 0),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                decoration: BoxDecoration(
                  color: _activeChartIndex == 0
                      ? AppColors.neonTeal.withOpacity(0.12)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: Text(
                  'Category Allocation',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: _activeChartIndex == 0 ? FontWeight.bold : FontWeight.normal,
                    color: _activeChartIndex == 0 ? AppColors.neonTeal : AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _activeChartIndex = 1),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                decoration: BoxDecoration(
                  color: _activeChartIndex == 1
                      ? AppColors.neonTeal.withOpacity(0.12)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: Text(
                  'Cash Flow',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: _activeChartIndex == 1 ? FontWeight.bold : FontWeight.normal,
                    color: _activeChartIndex == 1 ? AppColors.neonTeal : AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryDistributionSection() {
    final distribution = ref.watch(monthlyCategoryDistributionProvider(
      month: _selectedMonth,
      type: _selectedType,
    ));

    final selectedYearMonth = _selectedMonth.year * 100 + _selectedMonth.month;
    final budgetsAsync = ref.watch(monthlyBudgetsProvider(selectedYearMonth));

    double totalAmount = 0.0;
    distribution.forEach((key, val) => totalAmount += val);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Transaction Type Pill Filters
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildTypePill('expense', 'Expenses'),
            const SizedBox(width: 8),
            _buildTypePill('income', 'Income'),
            const SizedBox(width: 8),
            _buildTypePill('transfer', 'Transfers'),
          ],
        ),
        const SizedBox(height: 20),

        if (distribution.isEmpty) ...[
          const SizedBox(height: 40),
          Center(
            child: GlassBlur(
              borderRadius: 20,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
                child: Column(
                  children: [
                    Icon(
                      Icons.pie_chart_outline_rounded,
                      color: AppColors.textMuted.withOpacity(0.5),
                      size: 48,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'No recorded ${_selectedType}s',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'There is no transaction data for this month.',
                      style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ] else ...[
          // Pie Chart and Legend Box
          GlassBlur(
            borderRadius: 20,
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                children: [
                  // Net sum header
                  Text(
                    'TOTAL ${_selectedType.toUpperCase()}',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    totalAmount.toIndianRupee(),
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  
                  // Global Budget Progress Bar
                  if (_selectedType == 'expense') ...[
                    budgetsAsync.maybeWhen(
                      data: (budgets) {
                        Budget? globalBudget;
                        for (final b in budgets) {
                          if (b.category == 'All') {
                            globalBudget = b;
                            break;
                          }
                        }
                        if (globalBudget == null) return const SizedBox.shrink();

                        final double ratio = globalBudget.amountLimit > 0 
                            ? totalAmount / globalBudget.amountLimit 
                            : 0.0;
                        final double progressVal = ratio.clamp(0.0, 1.0);
                        final color = ratio >= 1.0
                            ? Colors.redAccent
                            : (ratio >= 0.8 ? Colors.orangeAccent : AppColors.neonTeal);

                        return Padding(
                          padding: const EdgeInsets.only(top: 12.0, left: 16.0, right: 16.0),
                          child: Column(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: LinearProgressIndicator(
                                  value: progressVal,
                                  minHeight: 6,
                                  backgroundColor: AppColors.glassBorder,
                                  valueColor: AlwaysStoppedAnimation<Color>(color),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Global Budget Spent: ${(ratio * 100).toStringAsFixed(0)}%',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: ratio >= 1.0
                                          ? Colors.redAccent
                                          : (ratio >= 0.8 ? Colors.orangeAccent : AppColors.textSecondary),
                                    ),
                                  ),
                                  Text(
                                    'Limit: ${globalBudget.amountLimit.toIndianRupee()}',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                      orElse: () => const SizedBox.shrink(),
                    ),
                  ],
                  const SizedBox(height: 24),

                  // Chart Row
                  SizedBox(
                    height: 160,
                    child: PieChart(
                      PieChartData(
                        pieTouchData: PieTouchData(
                          touchCallback: (FlTouchEvent event, pieTouchResponse) {
                            if (!event.isInterestedForInteractions ||
                                pieTouchResponse == null ||
                                pieTouchResponse.touchedSection == null) {
                              return;
                            }
                            if (event is FlTapUpEvent) {
                              final touchedIndex = pieTouchResponse.touchedSection!.touchedSectionIndex;
                              if (touchedIndex >= 0) {
                                final sortedEntries = distribution.entries.toList()
                                  ..sort((a, b) => b.value.compareTo(a.value));
                                if (touchedIndex < sortedEntries.length) {
                                  final categoryName = sortedEntries[touchedIndex].key;
                                  final txs = ref.read(transactionsProvider).valueOrNull ?? [];
                                  final filteredTxs = txs.where((tx) =>
                                      !tx.isDeleted &&
                                      tx.transactionType == _selectedType &&
                                      (!(_selectedType == 'income' && tx.isRefund && tx.linkedParentTxId != null)) &&
                                      tx.timestamp.year == _selectedMonth.year &&
                                      tx.timestamp.month == _selectedMonth.month &&
                                      (tx.category == categoryName || (tx.category.isEmpty && categoryName == 'Other'))
                                  ).toList();
                                  _showCategoryTransactionsBottomSheet(context, categoryName, filteredTxs);
                                }
                              }
                            }
                          },
                        ),
                        sections: () {
                          final sortedEntries = distribution.entries.toList()
                            ..sort((a, b) => b.value.compareTo(a.value));
                          return sortedEntries.map((entry) {
                            final categoryColor = CategoryUtils.getCategoryColor(entry.key, AppColors.neonTeal);
                            final pct = totalAmount > 0 ? (entry.value / totalAmount) * 100 : 0.0;
                            return PieChartSectionData(
                              color: categoryColor,
                              value: entry.value,
                              title: pct > 8 ? '${pct.toStringAsFixed(0)}%' : '',
                              radius: 36,
                              titleStyle: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Colors.black,
                              ),
                            );
                          }).toList();
                        }(),
                        sectionsSpace: 2,
                        centerSpaceRadius: 40,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Legends List
                  const Divider(color: AppColors.glassBorder, height: 1),
                  const SizedBox(height: 12),
                  () {
                    final budgets = budgetsAsync.valueOrNull ?? [];
                    final categoriesWithData = <String>{
                      ...distribution.keys,
                      ...budgets.map((b) => b.category).where((cat) => cat != 'All'),
                    }.toList();

                    // Sort the categories list in descending order of spending/percentage spend
                    categoriesWithData.sort((a, b) {
                      final valA = distribution[a] ?? 0.0;
                      final valB = distribution[b] ?? 0.0;
                      return valB.compareTo(valA);
                    });

                    return ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: categoriesWithData.length,
                      separatorBuilder: (context, index) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final categoryName = categoriesWithData[index];
                        final spendingVal = distribution[categoryName] ?? 0.0;
                        final categoryColor = CategoryUtils.getCategoryColor(categoryName, AppColors.neonTeal);
                        final pct = totalAmount > 0 ? (spendingVal / totalAmount) * 100 : 0.0;

                        // Find if this category has a budget limit configured
                        Budget? catBudget;
                        for (final b in budgets) {
                          if (b.category == categoryName) {
                            catBudget = b;
                            break;
                          }
                        }

                        final ratio = catBudget != null && catBudget.amountLimit > 0
                            ? spendingVal / catBudget.amountLimit
                            : 0.0;
                        final progressVal = ratio.clamp(0.0, 1.0);

                        return InkWell(
                          onTap: () {
                            final txs = ref.read(transactionsProvider).valueOrNull ?? [];
                            final filteredTxs = txs.where((tx) =>
                                !tx.isDeleted &&
                                tx.transactionType == _selectedType &&
                                (!(_selectedType == 'income' && tx.isRefund && tx.linkedParentTxId != null)) &&
                                tx.timestamp.year == _selectedMonth.year &&
                                tx.timestamp.month == _selectedMonth.month &&
                                (tx.category == categoryName || (tx.category.isEmpty && categoryName == 'Other'))
                            ).toList();
                            _showCategoryTransactionsBottomSheet(context, categoryName, filteredTxs);
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 10,
                                      height: 10,
                                      decoration: BoxDecoration(
                                        color: categoryColor,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Icon(
                                      CategoryUtils.getCategoryIcon(categoryName),
                                      size: 14,
                                      color: categoryColor.withOpacity(0.8),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        categoryName,
                                        style: const TextStyle(fontSize: 13, color: Colors.white),
                                      ),
                                    ),
                                    Text(
                                      '${pct.toStringAsFixed(1)}% (${spendingVal.toIndianRupee()})',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                                if (catBudget != null && _selectedType == 'expense') ...[
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(4),
                                          child: LinearProgressIndicator(
                                            value: progressVal,
                                            minHeight: 4,
                                            backgroundColor: AppColors.glassBorder,
                                            valueColor: AlwaysStoppedAnimation<Color>(
                                              ratio >= 1.0
                                                  ? Colors.redAccent
                                                  : (ratio >= 0.8 ? Colors.orangeAccent : categoryColor),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        '${(ratio * 100).toStringAsFixed(0)}% of ${catBudget.amountLimit.toIndianRupee()}',
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: ratio >= 1.0
                                              ? Colors.redAccent
                                              : (ratio >= 0.8 ? Colors.orangeAccent : AppColors.textMuted),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  }(),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCashFlowSection() {
    final cashFlow = ref.watch(monthlyCashFlowProvider(_selectedMonth));
    final income = cashFlow['income'] ?? 0.0;
    final expense = cashFlow['expense'] ?? 0.0;
    final netSavings = income - expense;

    if (income == 0 && expense == 0) {
      return Column(
        children: [
          const SizedBox(height: 40),
          Center(
            child: GlassBlur(
              borderRadius: 20,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
                child: Column(
                  children: [
                    Icon(
                      Icons.bar_chart_rounded,
                      color: AppColors.textMuted.withOpacity(0.5),
                      size: 48,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'No Cash Flow Recorded',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'There is no income or expense data for this month.',
                      style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    final double maxVal = income > expense ? income : expense;
    final double scaleMax = maxVal == 0 ? 1000 : maxVal * 1.15;

    return Column(
      children: [
        // Cash Flow Summary Cards
        Row(
          children: [
            Expanded(
              child: _buildCashFlowSummaryCard(
                'Income',
                income.toIndianRupee(),
                AppColors.neonEmerald,
                Icons.arrow_upward_rounded,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildCashFlowSummaryCard(
                'Expense',
                expense.toIndianRupee(),
                Colors.redAccent,
                Icons.arrow_downward_rounded,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Net Savings Summary
        GlassBlur(
          borderRadius: 20,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Net Savings',
                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
                Text(
                  '${netSavings >= 0 ? "+" : ""}${netSavings.toIndianRupee()}',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: netSavings >= 0 ? AppColors.neonEmerald : Colors.redAccent,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),

        // Double Bar Chart
        GlassBlur(
          borderRadius: 20,
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Income vs Expense Breakdown',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 30),
                SizedBox(
                  height: 200,
                  child: BarChart(
                    BarChartData(
                      alignment: BarChartAlignment.center,
                      maxY: scaleMax,
                      barTouchData: BarTouchData(enabled: true),
                      titlesData: FlTitlesData(
                        show: true,
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            getTitlesWidget: (double value, TitleMeta meta) {
                              if (value == 0) {
                                return const SideTitleWidget(
                                  axisSide: AxisSide.bottom,
                                  child: Text('Cash Flow', style: TextStyle(color: Colors.white, fontSize: 12)),
                                );
                              }
                              return const SizedBox.shrink();
                            },
                          ),
                        ),
                        leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                        rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      ),
                      gridData: const FlGridData(show: false),
                      borderData: FlBorderData(show: false),
                      barGroups: [
                        BarChartGroupData(
                          x: 0,
                          groupVertically: false,
                          barRods: [
                            BarChartRodData(
                              toY: income,
                              color: AppColors.neonEmerald,
                              width: 28,
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(8),
                                topRight: Radius.circular(8),
                              ),
                              backDrawRodData: BackgroundBarChartRodData(
                                show: true,
                                toY: scaleMax,
                                color: Colors.white.withOpacity(0.02),
                              ),
                            ),
                            BarChartRodData(toY: 0, width: 20, color: Colors.transparent), // spacer
                            BarChartRodData(
                              toY: expense,
                              color: Colors.redAccent,
                              width: 28,
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(8),
                                topRight: Radius.circular(8),
                              ),
                              backDrawRodData: BackgroundBarChartRodData(
                                show: true,
                                toY: scaleMax,
                                color: Colors.white.withOpacity(0.02),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                // Chart Legend
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _buildLegendDot(AppColors.neonEmerald, 'Income'),
                    const SizedBox(width: 24),
                    _buildLegendDot(Colors.redAccent, 'Expense'),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCashFlowSummaryCard(String label, String value, Color color, IconData icon) {
    return GlassBlur(
      borderRadius: 18,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 16),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLegendDot(Color color, String label) {
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
        ),
      ],
    );
  }

  Widget _buildTypePill(String type, String label) {
    final isSelected = _selectedType == type;
    final activeColor = _selectedType == 'expense'
        ? Colors.redAccent
        : (_selectedType == 'income' ? AppColors.neonEmerald : AppColors.neonTeal);

    return GestureDetector(
      onTap: () => setState(() => _selectedType = type),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? activeColor.withOpacity(0.15) : Colors.white.withOpacity(0.02),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? activeColor.withOpacity(0.5) : AppColors.glassBorder,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            color: isSelected ? activeColor : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
