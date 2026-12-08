import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';
import '../../core/app_colors.dart';
import '../../core/ui_text.dart';
import '../../core/app_links.dart';
import '../../providers/efb_providers.dart';

/// Authentic cockpit-style operational status bar for landscape tablet EFB.
/// Displays aircraft tag, active route pill, live Zulu/UTC clock, and SimConnect link.
class CockpitStatusBar extends ConsumerStatefulWidget {
  final bool hasUpdate;
  final String? latestVersion;
  final bool asTitleBar;

  const CockpitStatusBar({
    super.key,
    required this.hasUpdate,
    this.latestVersion,
    this.asTitleBar = false,
  });

  @override
  ConsumerState<CockpitStatusBar> createState() => _CockpitStatusBarState();
}

class _CockpitStatusBarState extends ConsumerState<CockpitStatusBar> {
  late Timer _clockTimer;
  DateTime _nowUtc = DateTime.now().toUtc();

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {
          _nowUtc = DateTime.now().toUtc();
        });
      }
    });
  }

  @override
  void dispose() {
    _clockTimer.cancel();
    super.dispose();
  }

  String _formatZulu(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s Z';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final depIcao = ref.watch(departureIcaoProvider);
    final arrIcao = ref.watch(arrivalIcaoProvider);
    final plannedDistance = ref.watch(plannedDistanceProvider);
    final callSign = ref.watch(callSignProvider);
    final registration = ref.watch(registrationProvider);
    final paxCount = ref.watch(paxCountProvider);
    final simbriefLoaded = ref.watch(simbriefLoadedProvider);
    final mission = ref.watch(missionProfileProvider);

    final hasRoute = depIcao.isNotEmpty && arrIcao.isNotEmpty;
    final isFlightLoaded =
        simbriefLoaded ||
        (callSign.isNotEmpty && callSign != '--') ||
        (registration.isNotEmpty && registration != '--');

    final updateBanner = widget.hasUpdate && widget.latestVersion != null
        ? Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: colors.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: colors.accent.withValues(alpha: 0.4),
                width: 1,
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, color: colors.accent, size: 16),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'UPDATE AVAILABLE: v${widget.latestVersion} is ready on flightsim.to',
                    style: uiText(
                      context,
                      size: 11,
                      weight: FontWeight.bold,
                      color: colors.accent,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    final url = Uri.parse(AppLinks.flightsimTo);
                    try {
                      await launchUrl(url);
                    } catch (_) {}
                  },
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'GET UPDATE',
                    style: uiText(
                      context,
                      size: 11,
                      weight: FontWeight.w900,
                      color: colors.accent,
                    ),
                  ),
                ),
              ],
            ),
          )
        : null;

    final barContent = Container(
      padding: EdgeInsets.symmetric(
        horizontal: widget.asTitleBar ? 12 : 10,
        vertical: widget.asTitleBar ? 6 : 8,
      ),
      decoration: widget.asTitleBar
          ? BoxDecoration(
              color: colors.surface,
              border: Border(
                bottom: BorderSide(
                  color: colors.dividerStrong.withValues(alpha: 0.7),
                  width: 1.0,
                ),
              ),
            )
          : BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: colors.dividerStrong.withValues(alpha: 0.7),
                width: 1.2,
              ),
            ),
      child: Row(
        children: [
          if (widget.asTitleBar &&
              defaultTargetPlatform == TargetPlatform.macOS)
            const SizedBox(width: 70),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Flight Deck Identity: Call Sign, Reg, Pax (solid amber
                  // once a flight is loaded, quiet "--" before).
                  ...[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildHeaderPill(
                          context,
                          label: 'C/S',
                          valueOnlyWhenPopulated: true,
                          value: callSign,
                          isPopulated:
                              callSign.isNotEmpty && callSign != '--',
                        ),
                        const SizedBox(width: 5),
                        _buildHeaderPill(
                          context,
                          label: 'REG',
                          valueOnlyWhenPopulated: true,
                          value: registration,
                          isPopulated:
                              registration.isNotEmpty && registration != '--',
                        ),
                        const SizedBox(width: 5),
                        _buildHeaderPill(
                          context,
                          label: 'PAX',
                          value: isFlightLoaded ? '$paxCount' : '--',
                          isPopulated: isFlightLoaded,
                        ),
                      ],
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 1,
                      height: 18,
                      color: colors.dividerStrong.withValues(alpha: 0.5),
                    ),
                    const SizedBox(width: 8),
                  ],

                  // Route pill
                  Semantics(
                    label: hasRoute
                        ? 'Active route: $depIcao to $arrIcao, ${plannedDistance.round()} nautical miles'
                        : 'No active route set',
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.resultsBg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: colors.dividerStrong.withValues(alpha: 0.5),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (hasRoute) ...[
                            Text(
                              depIcao,
                              style: uiText(
                                context,
                                size: 12,
                                weight: FontWeight.w900,
                                color: colors.departure,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Icon(
                              Icons.arrow_forward,
                              size: 12,
                              color: colors.textDim,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              arrIcao,
                              style: uiText(
                                context,
                                size: 12,
                                weight: FontWeight.w900,
                                color: colors.arrival,
                              ),
                            ),
                            if (plannedDistance > 0) ...[
                              const SizedBox(width: 5),
                              Text(
                                '• ${plannedDistance.round()} NM',
                                style: uiText(
                                  context,
                                  size: 11,
                                  weight: FontWeight.w600,
                                  color: colors.textDim,
                                ),
                              ),
                            ],
                          ] else ...[
                            Text(
                              'NO ACTIVE ROUTE',
                              style: uiText(
                                context,
                                size: 11,
                                weight: FontWeight.w700,
                                color: colors.textDim,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 1,
                    height: 18,
                    color: colors.dividerStrong.withValues(alpha: 0.5),
                  ),
                  const SizedBox(width: 8),

                  // Planned flight times (from the fuel/mission profile).
                  for (final (i, t) in [
                    ('ETE', mission.totalTimeH),
                    ('CLB', mission.climb.timeH + mission.accel.timeH),
                    ('CRZ', mission.cruise.timeH),
                    ('DES', mission.descent.timeH),
                  ].indexed) ...[
                    if (i > 0) const SizedBox(width: 5),
                    _buildHeaderPill(
                      context,
                      label: t.$1,
                      value: hasRoute ? _hhmm(t.$2) : '--',
                      isPopulated: false,
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),

          // Live Zulu / UTC Clock (always right-aligned)
          Semantics(
            label: 'Universal Coordinated Time Zulu: ${_formatZulu(_nowUtc)}',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: colors.resultsBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: colors.dividerStrong.withValues(alpha: 0.6),
                  width: 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.schedule, size: 14, color: colors.accent),
                  const SizedBox(width: 6),
                  Text(
                    _formatZulu(_nowUtc),
                    style: uiText(
                      context,
                      size: 12,
                      weight: FontWeight.w900,
                      color: colors.textPrimary,
                      letterSpacing: 1.0,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.asTitleBar &&
              defaultTargetPlatform != TargetPlatform.macOS) ...[
            const SizedBox(width: 10),
            Container(
              width: 1,
              height: 18,
              color: colors.dividerStrong.withValues(alpha: 0.5),
            ),
            const SizedBox(width: 4),
            _WindowCaptionButton(
              icon: Icons.remove,
              tooltip: 'Minimize',
              onTap: () => windowManager.minimize(),
            ),
            _WindowCaptionButton(
              icon: Icons.crop_square_rounded,
              tooltip: 'Maximize / Restore',
              onTap: () async {
                if (await windowManager.isMaximized()) {
                  await windowManager.unmaximize();
                } else {
                  await windowManager.maximize();
                }
              },
            ),
            _WindowCaptionButton(
              icon: Icons.close,
              tooltip: 'Close',
              isClose: true,
              onTap: () => windowManager.close(),
            ),
          ],
        ],
      ),
    );

    final wrappedBar = widget.asTitleBar
        ? DragToMoveArea(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onDoubleTap: () async {
                if (await windowManager.isMaximized()) {
                  await windowManager.unmaximize();
                } else {
                  await windowManager.maximize();
                }
              },
              child: barContent,
            ),
          )
        : barContent;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.asTitleBar && updateBanner != null) updateBanner,
        wrappedBar,
        if (widget.asTitleBar && updateBanner != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: updateBanner,
          ),
      ],
    );
  }

  static String _hhmm(double hours) {
    final m = (hours * 60).round();
    return '${m ~/ 60}h ${(m % 60).toString().padLeft(2, '0')}m';
  }

  Widget _buildHeaderPill(
    BuildContext context, {
    required String label,
    required String value,
    bool? isPopulated,
    bool valueOnlyWhenPopulated = false,
  }) {
    final colors = context.colors;
    final populated = isPopulated ?? (value.isNotEmpty && value != '--');
    const activeText = Color(0xFF101012);

    return Semantics(
      label: '$label: ${value.isEmpty || value == "--" ? "none" : value}',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: populated ? colors.accent : colors.resultsBg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: populated
                ? colors.accent
                : colors.dividerStrong.withValues(alpha: 0.5),
            width: 1,
          ),
          boxShadow: populated
              ? [
                  BoxShadow(
                    color: colors.accent.withValues(alpha: 0.25),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!(valueOnlyWhenPopulated && populated))
            Text(
              '$label ',
              style: uiText(
                context,
                size: 8.5,
                weight: populated ? FontWeight.w800 : FontWeight.w700,
                color: populated
                    ? activeText.withValues(alpha: 0.75)
                    : colors.textDim,
                letterSpacing: 0.6,
              ),
            ),
            Text(
              value.isEmpty ? '--' : value,
              style: uiText(
                context,
                size: 11,
                weight: FontWeight.w900,
                color: populated ? activeText : colors.textDim,
                letterSpacing: 0.8,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WindowCaptionButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isClose;

  const _WindowCaptionButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isClose = false,
  });

  @override
  State<_WindowCaptionButton> createState() => _WindowCaptionButtonState();
}

class _WindowCaptionButtonState extends State<_WindowCaptionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            width: 30,
            height: 26,
            decoration: BoxDecoration(
              color: _hovered
                  ? (widget.isClose ? colors.error : colors.resultsBg)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              widget.icon,
              size: 15,
              color: _hovered && widget.isClose
                  ? Colors.white
                  : colors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
