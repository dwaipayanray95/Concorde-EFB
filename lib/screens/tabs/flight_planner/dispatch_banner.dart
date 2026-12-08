import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/app_colors.dart';
import '../../../core/ui_text.dart';
import '../../../providers/efb_providers.dart';

/// One-glance dispatch decision for the whole plan: GO, GO with cautions,
/// or NO-GO with every blocking reason listed.
class DispatchBanner extends ConsumerStatefulWidget {
  const DispatchBanner({super.key});

  @override
  ConsumerState<DispatchBanner> createState() => _DispatchBannerState();
}

class _DispatchBannerState extends ConsumerState<DispatchBanner> {
  /// On short (phone-landscape) screens the banner starts as a single line
  /// and expands on tap.
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final d = ref.watch(dispatchSummaryProvider);
    final (label, color, fg) = !d.isGo
        ? ('NO-GO', colors.error, Colors.white)
        : d.cautions.isNotEmpty
        ? ('GO · CAUTION', colors.accent, const Color(0xFF101012))
        : ('GO', colors.success, Colors.white);
    final allItems = [
      ...d.noGo.map((t) => (t, true)),
      ...d.cautions.map((t) => (t, false)),
    ];
    final compact = MediaQuery.sizeOf(context).height < 560 && !_expanded;
    final items = compact ? allItems.take(1).toList() : allItems;
    final hidden = allItems.length - items.length;

    // Solid status block: the whole banner takes the solid status colour,
    // while grouped telemetry pills sit on high-contrast dark chips.
    final dim = fg.withValues(alpha: 0.78);
    // When dispatch is GO, the numbers the crew needs at a glance.
    final quick = d.isGo ? _quickFigures() : const <(String, String)>[];
    final depFigures = quick
        .where((e) => _depKeys.contains(e.$1))
        .toList(growable: false);
    final arrFigures = quick
        .where((e) => _arrKeys.contains(e.$1))
        .toList(growable: false);

    return GestureDetector(
      onTap: allItems.length > 1
          ? () => setState(() => _expanded = !_expanded)
          : null,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: compact ? 8 : 10,
        ),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        d.isGo
                            ? (d.cautions.isEmpty
                                  ? Icons.check_circle
                                  : Icons.warning_amber_rounded)
                            : Icons.block,
                        size: 16,
                        color: fg,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'DISPATCH $label',
                        style: uiText(
                          context,
                          size: 13,
                          weight: FontWeight.w900,
                          color: fg,
                          letterSpacing: 1,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(width: 1, height: 16, color: dim),
                      const SizedBox(width: 10),
                      Expanded(
                        // Clean compact GO: the quick figures sit right in this row.
                        child: items.isEmpty && quick.isNotEmpty && compact
                            ? _figures(context, quick, fg, dim)
                            : Text(
                                items.isEmpty
                                    ? 'All fuel, weight, runway and weather checks passed.'
                                    : [
                                        ...items.map((i) => i.$1.toUpperCase()),
                                        if (hidden > 0) '+$hidden MORE',
                                      ].join('  ·  '),
                                maxLines: compact ? 1 : 4,
                                softWrap: true,
                                overflow: compact
                                    ? TextOverflow.ellipsis
                                    : TextOverflow.visible,
                                style: uiText(
                                  context,
                                  size: 11,
                                  weight: FontWeight.w700,
                                  color: fg,
                                  letterSpacing: 0.4,
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
                if (quick.isNotEmpty && !compact) ...[
                  const SizedBox(width: 12),
                  _vSpeedTiles(context, quick),
                ],
              ],
            ),
            if (quick.isNotEmpty && !compact) ...[
              const SizedBox(height: 8),
              Container(height: 1, color: dim.withValues(alpha: 0.30)),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    if (depFigures.isNotEmpty) _groupChip(context, depFigures),
                    if (arrFigures.isNotEmpty) _groupChip(context, arrFigures),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static const _vKeys = {'V1', 'VR', 'V2'};
  static const _depKeys = {'DEP', 'TOW', 'FUEL', 'FL'};
  static const _arrKeys = {'ARR', 'LW', 'VAPP', 'VTT'};

  Widget _vSpeedTiles(BuildContext context, List<(String, String)> quick) {
    final colors = context.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (k, v) in quick.where((e) => _vKeys.contains(e.$1)))
          Container(
            margin: const EdgeInsets.only(left: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.dark.bg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: colors.accent, width: 1.2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  k,
                  style: uiText(
                    context,
                    size: 11,
                    weight: FontWeight.w800,
                    color: colors.accent,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  v,
                  style: uiText(
                    context,
                    size: 16,
                    weight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _groupChip(BuildContext context, List<(String, String)> figures) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.dark.bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.12),
          width: 1,
        ),
      ),
      child: _figures(
        context,
        figures,
        Colors.white,
        Colors.white.withValues(alpha: 0.65),
      ),
    );
  }

  Widget _figureSpan(
    BuildContext context,
    String k,
    String v,
    Color fg,
    Color dim,
  ) {
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$k ',
            style: uiText(
              context,
              size: 10,
              weight: FontWeight.w700,
              color: dim,
              letterSpacing: 0.8,
            ),
          ),
          TextSpan(
            text: v,
            style: uiText(
              context,
              size: 14,
              weight: FontWeight.w900,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }

  Widget _figures(
    BuildContext context,
    List<(String, String)> quick,
    Color fg,
    Color dim,
  ) {
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      children: [
        for (final (k, v) in quick) _figureSpan(context, k, v, fg, dim),
      ],
    );
  }

  /// V-speeds, weights, fuel, level and runways for a GO plan.
  List<(String, String)> _quickFigures() {
    final to = ref.watch(takeoffSpeedsProvider);
    final ldg = ref.watch(landingSpeedsProvider);
    final w = ref.watch(weightsProvider);
    final mission = ref.watch(missionProfileProvider);
    // The level actually flown (can be below the selected one on a short
    // sector).
    final fl = mission.targetCruiseFl;
    final depRwy = ref.watch(departureRunwayProvider)?.id;
    final arrRwy = ref.watch(arrivalRunwayProvider)?.id;
    String t(double kg) => '${(kg / 1000).toStringAsFixed(1)} T';
    return [
      ('V1', '${to.v1.round()}'),
      ('VR', '${to.vr.round()}'),
      ('V2', '${to.v2.round()}'),
      if (depRwy != null) ('DEP', depRwy),
      ('TOW', t(w.tow)),
      ('FUEL', t(w.fuelOnBoard)),
      ('FL', fl.toString().padLeft(3, '0')),
      if (arrRwy != null) ('ARR', arrRwy),
      ('LW', t(w.lw)),
      ('VAPP', '${ldg.vapp.round()}'),
      ('VTT', '${ldg.vtt.round()}'),
    ];
  }
}
