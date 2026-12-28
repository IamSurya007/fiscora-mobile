import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/app_motion.dart';
import '../constants/app_text_styles.dart';
import '../constants/app_theme.dart';

/// Primary navigation: a slim floating pill. Budgets live inside the
/// Transactions screen, and Profile opens from the picture on Home.
///
/// Slots: 0 Home · 1 Transactions · 2 Loans · 3 Investments
class AppBottomNav extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const AppBottomNav({super.key, required this.currentIndex, required this.onTap});

  static const double height = 54;

  static const _items = [
    (Icons.home_outlined, 'Home'),
    (Icons.receipt_long_outlined, 'Transactions'),
    (Icons.handshake_outlined, 'Loans'),
    (Icons.savings_outlined, 'Invest'),
  ];

  @override
  Widget build(BuildContext context) {
    final side = MediaQuery.sizeOf(context).width < 340 ? 10.0 : 16.0;
    // 8 above whatever the system draws at the bottom, gesture line or buttons.
    final bottom = MediaQuery.viewPaddingOf(context).bottom + 8;
    return Padding(
      padding: EdgeInsets.fromLTRB(side, 0, side, bottom),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: AppColors.cardSurface,
              borderRadius: BorderRadius.circular(height / 2),
              boxShadow: floatingShadow,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final slotWidth = constraints.maxWidth / _items.length;
                return Stack(
                  children: [
                    // One highlight that slides to the selected tab.
                    AnimatedPositioned(
                      key: const ValueKey('nav-highlight'),
                      duration: motion(context, AppMotion.nav),
                      curve: AppMotion.curve,
                      left: currentIndex * slotWidth + 4,
                      top: 4,
                      bottom: 4,
                      width: slotWidth - 8,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: AppColors.activeNavBg,
                          borderRadius: BorderRadius.circular((height - 8) / 2),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        for (final (i, item) in _items.indexed)
                          _NavItem(icon: item.$1, label: item.$2, isActive: currentIndex == i, onTap: () => onTap(i)),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  const _NavItem({required this.icon, required this.label, required this.isActive, required this.onTap});

  @override
  Widget build(BuildContext context) => Expanded(
        child: Semantics(
          button: true,
          selected: isActive,
          label: label,
          excludeSemantics: true,
          onTap: onTap,
          child: GestureDetector(
            onTap: onTap,
            behavior: HitTestBehavior.opaque,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 25, color: isActive ? AppColors.primaryNavy : AppColors.textSecondary),
                const SizedBox(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: AppTextStyles.navLabel(selected: isActive),
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.1),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
