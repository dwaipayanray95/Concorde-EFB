import 'package:flutter/material.dart';
import '../../widgets/entrance_fader.dart';
import '../../core/app_colors.dart';
import '../../core/ui_text.dart';
import '../widgets/app_footer.dart';
import 'flight_planner/dispatch_banner.dart';
import 'flight_planner/flight_plan_section.dart';
import 'flight_planner/cruise_fuel_section.dart';
import 'flight_planner/performance_calculator_section.dart';

/// Flight Planner tab: sub-segmented between [ROUTE & FUEL] and [PERFORMANCE CALCULATOR]
/// for optimal landscape tablet display without overwhelming vertical scrolling.
class FlightPlannerTab extends StatefulWidget {
  const FlightPlannerTab({super.key});

  @override
  State<FlightPlannerTab> createState() => _FlightPlannerTabState();
}

class _FlightPlannerTabState extends State<FlightPlannerTab> {
  int _activeSubTab = 0; // 0: Route & Fuel, 1: Performance & Speeds

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Dispatch decision first, above the Planner / Performance selector.
        const DispatchBanner(),
        const SizedBox(height: 8),

        // Authentic Cockpit MFD Bezel Segmented Softkey Strip (Full-width tabbed selector)
        Container(
          height: 42,
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: colors.dividerStrong.withValues(alpha: isDark ? 0.6 : 0.8),
              width: 1.0,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              Expanded(
                child: _buildSubTabButton(
                  context,
                  index: 0,
                  label: 'ROUTE & FUEL PLANNING',
                  icon: Icons.alt_route,
                ),
              ),
              Container(
                width: 1,
                height: 24,
                color: colors.dividerStrong.withValues(alpha: isDark ? 0.4 : 0.6),
              ),
              Expanded(
                child: _buildSubTabButton(
                  context,
                  index: 1,
                  label: 'PERFORMANCE CALCULATOR',
                  icon: Icons.speed,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Sub-tab content
        if (_activeSubTab == 0) ...[
          EntranceFader(
            key: const ValueKey('subtab-route-fuel'),
            delay: const Duration(milliseconds: 60),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FlightPlanSection(),
                SizedBox(height: 10),
                CruiseAndFuelSection(),
                SizedBox(height: 12),
                AppFooter(),
              ],
            ),
          ),
        ] else ...[
          EntranceFader(
            key: const ValueKey('subtab-perf-speeds'),
            delay: const Duration(milliseconds: 60),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PerformanceCalculatorSection(),
                SizedBox(height: 12),
                AppFooter(),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSubTabButton(
    BuildContext context, {
    required int index,
    required String label,
    required IconData icon,
  }) {
    final colors = context.colors;
    final isSelected = _activeSubTab == index;
    final activeBg = colors.accent;
    final activeText = const Color(0xFF090B10);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => setState(() => _activeSubTab = index),
        hoverColor: isSelected ? null : colors.resultsBg.withValues(alpha: 0.4),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          color: isSelected ? activeBg : Colors.transparent,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: isSelected ? activeText : colors.textDim,
                ),
                const SizedBox(width: 10),
                Text(
                  label,
                  style: uiText(
                    context,
                    size: 13,
                    weight: isSelected ? FontWeight.w900 : FontWeight.w700,
                    color: isSelected ? activeText : colors.textSecondary,
                    letterSpacing: 2.4,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
