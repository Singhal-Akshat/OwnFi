import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/theme.dart';
import '../../../../core/providers.dart';
import '../../../../core/utils/category_utils.dart';
import '../../../../features/cards_loans/models/card_loan_models.dart';

class FilterBottomSheet extends ConsumerWidget {
  const FilterBottomSheet({super.key});

  static void show(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => const FilterBottomSheet(),
    );
  }

  static String _getMonthName(int month) {
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];
    return months[month - 1];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeType = ref.watch(transactionTypeFilterProvider);
    final activeCategories = ref.watch(transactionCategoryFilterProvider);
    final activeAccounts = ref.watch(transactionAccountFilterProvider);
    final activeSort = ref.watch(transactionSortProvider);
    final activeMonth = ref.watch(transactionMonthFilterProvider);
    final activeDateRange = ref.watch(transactionDateRangeFilterProvider);

    final bankAccounts = ref.watch(bankAccountsProvider).valueOrNull ?? [];
    final creditCards = ref.watch(creditCardsProvider).valueOrNull ?? [];

    final List<MapEntry<DateTime?, String>> monthOptions = [
      const MapEntry(null, 'All Time'),
    ];

    final now = DateTime.now();
    for (int i = 0; i < 12; i++) {
      final mDate = DateTime(now.year, now.month - i);
      final monthName = _getMonthName(mDate.month);
      monthOptions.add(MapEntry(mDate, '$monthName ${mDate.year}'));
    }

    return GlassBlur(
      borderRadius: 24,
      blurX: 30,
      blurY: 30,
      child: Container(
        padding: const EdgeInsets.all(24.0),
        decoration: BoxDecoration(
          color: AppColors.obsidianSurface.withOpacity(0.85),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(24),
            topRight: Radius.circular(24),
          ),
          border: const Border(
            top: BorderSide(color: AppColors.glassBorder),
          ),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Filters & Sorting',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      ref.read(transactionTypeFilterProvider.notifier).state = null;
                      ref.read(transactionCategoryFilterProvider.notifier).state = {};
                      ref.read(transactionAccountFilterProvider.notifier).state = {};
                      ref.read(transactionDateRangeFilterProvider.notifier).state = null;
                      ref.read(transactionSortProvider.notifier).state = 'date_desc';
                      ref.read(transactionSearchQueryProvider.notifier).state = '';
                      final currentNow = DateTime.now();
                      ref.read(transactionMonthFilterProvider.notifier).state = DateTime(currentNow.year, currentNow.month);
                    },
                    child: const Text(
                      'Reset All',
                      style: TextStyle(color: Colors.orangeAccent, fontSize: 13),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Sort By Section
              const Text(
                'SORT BY',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textSecondary,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: activeSort,
                dropdownColor: AppColors.obsidianSurface,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                items: const [
                  DropdownMenuItem(value: 'date_desc', child: Text('Date: Newest First')),
                  DropdownMenuItem(value: 'date_asc', child: Text('Date: Oldest First')),
                  DropdownMenuItem(value: 'amount_desc', child: Text('Amount: High to Low')),
                  DropdownMenuItem(value: 'amount_asc', child: Text('Amount: Low to High')),
                ],
                onChanged: (val) {
                  if (val != null) {
                    ref.read(transactionSortProvider.notifier).state = val;
                  }
                },
              ),
              const SizedBox(height: 20),

              // Month & Date Range Section
              const Text(
                'DATE RANGE / MONTH',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textSecondary,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<DateTime?>(
                value: activeDateRange != null
                    ? null
                    : (activeMonth != null ? DateTime(activeMonth.year, activeMonth.month) : null),
                dropdownColor: AppColors.obsidianSurface,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                items: monthOptions.map((entry) {
                  return DropdownMenuItem<DateTime?>(
                    value: entry.key != null ? DateTime(entry.key!.year, entry.key!.month) : null,
                    child: Text(entry.value),
                  );
                }).toList(),
                onChanged: (val) {
                  ref.read(transactionDateRangeFilterProvider.notifier).state = null;
                  ref.read(transactionMonthFilterProvider.notifier).state = val;
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.date_range_rounded, size: 18, color: AppColors.neonTeal),
                      label: Text(
                        activeDateRange != null
                            ? '${activeDateRange.start.day}/${activeDateRange.start.month}/${activeDateRange.start.year} - ${activeDateRange.end.day}/${activeDateRange.end.month}/${activeDateRange.end.year}'
                            : 'Select Custom Date Range',
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                          color: activeDateRange != null ? AppColors.neonTeal : AppColors.glassBorder,
                        ),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                      ),
                      onPressed: () async {
                        final picked = await showDateRangePicker(
                          context: context,
                          firstDate: DateTime(2020),
                          lastDate: DateTime.now().add(const Duration(days: 365)),
                          initialDateRange: activeDateRange,
                          builder: (context, child) {
                            return Theme(
                              data: Theme.of(context).copyWith(
                                colorScheme: const ColorScheme.dark(
                                  primary: AppColors.neonTeal,
                                  onPrimary: Colors.black,
                                  surface: AppColors.obsidianSurface,
                                  onSurface: Colors.white,
                                ),
                              ),
                              child: child!,
                            );
                          },
                        );
                        if (picked != null) {
                          ref.read(transactionMonthFilterProvider.notifier).state = null;
                          ref.read(transactionDateRangeFilterProvider.notifier).state = picked;
                        }
                      },
                    ),
                  ),
                  if (activeDateRange != null) ...[
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.orangeAccent, size: 20),
                      tooltip: 'Clear date range',
                      onPressed: () {
                        ref.read(transactionDateRangeFilterProvider.notifier).state = null;
                      },
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 20),

              // Transaction Type Section
              const Text(
                'TRANSACTION TYPE',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textSecondary,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _buildTypeChip(ref, null, 'All', activeType),
                  const SizedBox(width: 8),
                  _buildTypeChip(ref, 'expense', 'Expense', activeType),
                  const SizedBox(width: 8),
                  _buildTypeChip(ref, 'income', 'Income', activeType),
                  const SizedBox(width: 8),
                  _buildTypeChip(ref, 'transfer', 'Transfer', activeType),
                ],
              ),
              const SizedBox(height: 20),

              // Category Section (Multi-select)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    activeCategories.isEmpty
                        ? 'CATEGORIES (ALL)'
                        : 'CATEGORIES (${activeCategories.length} SELECTED)',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textSecondary,
                      letterSpacing: 0.8,
                    ),
                  ),
                  if (activeCategories.isNotEmpty)
                    GestureDetector(
                      onTap: () => ref.read(transactionCategoryFilterProvider.notifier).state = {},
                      child: const Text(
                        'Clear',
                        style: TextStyle(fontSize: 11, color: Colors.orangeAccent),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              FutureBuilder<SharedPreferences>(
                future: SharedPreferences.getInstance(),
                builder: (context, snapshot) {
                  const defaultExpense = ['Food', 'Shopping', 'Bills', 'Entertainment', 'Travel', 'Health', 'Education', 'Other'];
                  const defaultIncome = ['Salary', 'Investment', 'Family Money transfer', 'Friend money transfer', 'Due Amount', 'Other'];
                  const defaultTransfer = ['Internal transfer', 'Credit card payment', 'Investment', 'Other'];

                  final prefs = snapshot.data;
                  final expenseCats = prefs?.getStringList('categories_expense') ?? defaultExpense;
                  final incomeCats = prefs?.getStringList('categories_income') ?? defaultIncome;
                  final transferCats = prefs?.getStringList('categories_transfer') ?? defaultTransfer;

                  final List<String> categories;
                  if (activeType == 'expense') {
                    categories = expenseCats;
                  } else if (activeType == 'income') {
                    categories = incomeCats;
                  } else if (activeType == 'transfer') {
                    categories = transferCats;
                  } else {
                    categories = <String>{
                      ...expenseCats,
                      ...incomeCats,
                      ...transferCats,
                    }.toList();
                  }

                  return Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: categories.map((cat) {
                      final isSelected = activeCategories.contains(cat);
                      return FilterChip(
                        avatar: Icon(
                          CategoryUtils.getCategoryIcon(cat),
                          size: 14,
                          color: isSelected
                              ? Colors.black
                              : CategoryUtils.getCategoryColor(cat, Colors.white),
                        ),
                        label: Text(
                          cat,
                          style: TextStyle(
                            color: isSelected ? Colors.black : Colors.white,
                            fontSize: 12,
                          ),
                        ),
                        selected: isSelected,
                        selectedColor: AppColors.neonTeal,
                        backgroundColor: Colors.white.withOpacity(0.05),
                        checkmarkColor: Colors.black,
                        showCheckmark: false,
                        onSelected: (selected) {
                          final next = Set<String>.from(activeCategories);
                          if (selected) {
                            next.add(cat);
                          } else {
                            next.remove(cat);
                          }
                          ref.read(transactionCategoryFilterProvider.notifier).state = next;
                        },
                      );
                    }).toList(),
                  );
                },
              ),
              const SizedBox(height: 20),

              // Card / Account Section (Multi-select)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    activeAccounts.isEmpty
                        ? 'CARDS / ACCOUNTS (ALL)'
                        : 'CARDS / ACCOUNTS (${activeAccounts.length} SELECTED)',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textSecondary,
                      letterSpacing: 0.8,
                    ),
                  ),
                  if (activeAccounts.isNotEmpty)
                    GestureDetector(
                      onTap: () => ref.read(transactionAccountFilterProvider.notifier).state = {},
                      child: const Text(
                        'Clear',
                        style: TextStyle(fontSize: 11, color: Colors.orangeAccent),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ...bankAccounts.map((acc) {
                    final key = 'bank:${acc.id}';
                    final isSelected = activeAccounts.contains(key);
                    return FilterChip(
                      avatar: Icon(
                        Icons.account_balance_rounded,
                        size: 14,
                        color: isSelected ? Colors.black : AppColors.neonTeal,
                      ),
                      label: Text(
                        acc.bankName,
                        style: TextStyle(
                          color: isSelected ? Colors.black : Colors.white,
                          fontSize: 12,
                        ),
                      ),
                      selected: isSelected,
                      selectedColor: AppColors.neonTeal,
                      backgroundColor: Colors.white.withOpacity(0.05),
                      showCheckmark: false,
                      onSelected: (selected) {
                        final next = Set<String>.from(activeAccounts);
                        if (selected) {
                          next.add(key);
                        } else {
                          next.remove(key);
                        }
                        ref.read(transactionAccountFilterProvider.notifier).state = next;
                      },
                    );
                  }),
                  ...creditCards.map((card) {
                    final key = card.id.toString();
                    final isSelected = activeAccounts.contains(key);
                    return FilterChip(
                      avatar: Icon(
                        Icons.credit_card_rounded,
                        size: 14,
                        color: isSelected ? Colors.black : AppColors.neonPink,
                      ),
                      label: Text(
                        card.cardName,
                        style: TextStyle(
                          color: isSelected ? Colors.black : Colors.white,
                          fontSize: 12,
                        ),
                      ),
                      selected: isSelected,
                      selectedColor: AppColors.neonTeal,
                      backgroundColor: Colors.white.withOpacity(0.05),
                      showCheckmark: false,
                      onSelected: (selected) {
                        final next = Set<String>.from(activeAccounts);
                        if (selected) {
                          next.add(key);
                        } else {
                          next.remove(key);
                        }
                        ref.read(transactionAccountFilterProvider.notifier).state = next;
                      },
                    );
                  }),
                ],
              ),
              const SizedBox(height: 30),

              // Close / Apply button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.neonTeal,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Apply & Close', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTypeChip(WidgetRef ref, String? value, String label, String? activeValue) {
    final isSelected = value == activeValue;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          color: isSelected ? Colors.black : Colors.white,
          fontSize: 12,
        ),
      ),
      selected: isSelected,
      selectedColor: AppColors.neonTeal,
      backgroundColor: Colors.white.withOpacity(0.05),
      onSelected: (selected) {
        if (selected) {
          ref.read(transactionTypeFilterProvider.notifier).state = value;
        }
      },
    );
  }
}
