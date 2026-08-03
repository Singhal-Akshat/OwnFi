import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_personal_tracker/core/theme.dart';
import 'package:my_personal_tracker/core/providers.dart';
import 'package:my_personal_tracker/core/utils/category_utils.dart';
import 'package:my_personal_tracker/core/animated_gradient_background.dart';

class InsightsCategoriesPage extends ConsumerStatefulWidget {
  const InsightsCategoriesPage({super.key});

  @override
  ConsumerState<InsightsCategoriesPage> createState() => _InsightsCategoriesPageState();
}

class _InsightsCategoriesPageState extends ConsumerState<InsightsCategoriesPage> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final excluded = ref.watch(insightsExcludedCategoriesProvider);

    return Scaffold(
      body: Stack(
        children: [
          // Background Gradient (matches premium design theme)
          const AnimatedGradientBackground(),
          
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Custom Premium Header
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
                        onPressed: () => Navigator.pop(context),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Insights Category Settings',
                        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16.0),
                    child: Text(
                      'Choose which categories to include or exclude from your Insights charts and Cash Flow overview.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Tab Bar (matches style of app)
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.02),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.glassBorder, width: 0.8),
                    ),
                    child: TabBar(
                      controller: _tabController,
                      indicatorColor: AppColors.neonTeal,
                      indicatorSize: TabBarIndicatorSize.tab,
                      labelColor: AppColors.neonTeal,
                      unselectedLabelColor: AppColors.textSecondary,
                      dividerColor: Colors.transparent,
                      tabs: const [
                        Tab(text: 'Expense'),
                        Tab(text: 'Income'),
                        Tab(text: 'Transfer'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Tab Views
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        _buildCategoryList(context, 'expense', excluded),
                        _buildCategoryList(context, 'income', excluded),
                        _buildCategoryList(context, 'transfer', excluded),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryList(BuildContext context, String type, List<String> excluded) {
    return FutureBuilder<SharedPreferences>(
      future: SharedPreferences.getInstance(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator(color: AppColors.neonTeal));
        }
        final prefs = snapshot.data!;
        final key = 'categories_$type';
        final defaultCats = type == 'expense'
            ? ['Food', 'Shopping', 'Bills', 'Entertainment', 'Travel', 'Health', 'Education', 'Other']
            : (type == 'income'
                ? ['Salary', 'Investment', 'Family Money transfer', 'Friend money transfer', 'Due Amount', 'Other']
                : ['Internal transfer', 'Credit card payment', 'Investment', 'Other']);
        final cats = prefs.getStringList(key) ?? defaultCats;

        return GlassBlur(
          borderRadius: 20,
          child: ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: cats.length,
            separatorBuilder: (context, index) => const Divider(height: 1, color: AppColors.glassBorder),
            itemBuilder: (context, index) {
              final cat = cats[index];
              final icon = CategoryUtils.getCategoryIcon(cat);
              final color = CategoryUtils.getCategoryColor(cat, Colors.white70);
              final isIncluded = !excluded.contains(cat);

              return SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                title: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: color.withOpacity(0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, color: color, size: 20),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        cat,
                        style: const TextStyle(fontSize: 14, color: Colors.white, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ],
                ),
                value: isIncluded,
                activeColor: AppColors.neonTeal,
                onChanged: (val) {
                  ref.read(insightsExcludedCategoriesProvider.notifier).toggleCategory(cat);
                },
              );
            },
          ),
        );
      },
    );
  }
}
