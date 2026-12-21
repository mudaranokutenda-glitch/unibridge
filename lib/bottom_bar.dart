import 'package:flutter/material.dart';
import 'app_theme.dart';
import 'app_icons.dart';
import 'l10n.dart';

// ---------------- Bottom bar with a raised round "+" in the middle ----------------
// Requests | Marketplace | [+] | Student space | Profile
// The "+" itself is the floating button of the Home screen (docked in the notch).
// The tab numbers are the same as before: 0 Requests, 1 Marketplace, 2 Student space, 3 Profile.

// Space between the floating bar and the left/right edges of the screen.
const double _kBarSideMargin = 12;

// Draws the notch for the "+" at the right place when the bar has a side margin.
class _ShiftedNotch extends NotchedShape {
  final NotchedShape inner;
  final double dx;
  const _ShiftedNotch(this.inner, this.dx);

  @override
  Path getOuterPath(Rect host, Rect? guest) =>
      inner.getOuterPath(host, guest?.shift(Offset(-dx, 0)));
}

class AppBottomBar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  const AppBottomBar({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    // A floating bar: rounded, lifted off the bottom edge, with a soft shadow.
    // The pages scroll underneath it (Scaffold.extendBody on the home screen).
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            _kBarSideMargin, 0, _kBarSideMargin, 10),
        child: BottomAppBar(
      // The bar sits 12 px in from the left edge, but Flutter measures the
      // "+" from the screen edge. _ShiftedNotch moves the hole back by those
      // 12 px so it is exactly under the "+".
      shape: const _ShiftedNotch(
        AutomaticNotchedShape(
          RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(28))),
          CircleBorder(),
        ),
        _kBarSideMargin,
      ),
      clipBehavior: Clip.antiAlias,
      notchMargin: 6,
      height: 64,
      padding: EdgeInsets.zero,
      color: dark ? AppColors.darkCard : AppColors.card,
      surfaceTintColor: Colors.transparent,
      elevation: 14,
      shadowColor: dark ? Colors.black : AppColors.sky,
      child: Row(
        children: [
          _item(context, 0, null, Icons.swap_horiz, Icons.swap_horiz,
              tr('Requests')),
          _item(context, 1, 'marketplace', Icons.storefront_outlined,
              Icons.storefront, tr('Marketplace')),
          const SizedBox(width: 76), // room for the round "+"
          _item(context, 2, 'student_space', Icons.school_outlined,
              Icons.school, tr('Student space')),
          _item(context, 3, 'profile', Icons.person_outline, Icons.person,
              tr('Profile')),
        ],
      ),
        ),
      ),
    );
  }

  // iconName: the PNG in assets/icons (null = always a Material icon).
  Widget _item(BuildContext context, int index, String? iconName, IconData icon,
      IconData selectedIcon, String label) {
    final scheme = Theme.of(context).colorScheme;
    final selected = selectedIndex == index;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Expanded(
      child: InkWell(
        onTap: () => onSelect(index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // A soft blue circle sits behind the active tab.
              Container(
                width: 40,
                height: 30,
                decoration: BoxDecoration(
                  color: selected ? scheme.primaryContainer : Colors.transparent,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Center(
                  child: iconName == null
                      ? Icon(selected ? selectedIcon : icon,
                          color: color, size: 24)
                      : Opacity(
                          opacity: selected ? 1 : 0.6,
                          child: AppIcon(
                            name: iconName,
                            fallback: selected ? selectedIcon : icon,
                            color: color,
                            size: 24,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 1),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    color: color,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// The round "+" in the middle of the bar.
class NewRequestButton extends StatelessWidget {
  final VoidCallback onPressed;
  // On the Marketplace tab the "+" sells an item.
  final bool selling;
  const NewRequestButton(
      {super.key, required this.onPressed, this.selling = false});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 62,
      height: 62,
      child: FloatingActionButton(
        heroTag: 'new-request',
        tooltip: selling ? tr('Sell an item') : tr('New request'),
        onPressed: onPressed,
        child: const Icon(Icons.add, size: 32),
      ),
    );
  }
}
