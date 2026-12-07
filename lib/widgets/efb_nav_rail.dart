import 'package:flutter/material.dart';
import '../services/ad_consent_service.dart';
import '../features/flight_monitor/presentation/controllers/alert_chime.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/app_colors.dart';
import 'efb_dialog_backdrop.dart';
import '../core/ui_text.dart';
import '../core/app_links.dart';
import '../core/app_version.dart';
import '../core/sim_bridge_launcher.dart';
import '../providers/efb_providers.dart';
import '../features/flight_monitor/presentation/controllers/telemetry_provider.dart';
import '../features/flight_monitor/presentation/widgets/flight_monitor/android_beta_prompt.dart';

/// Authentic cockpit-style vertical navigation rail for landscape tablet EFB.
class EfbNavRail extends ConsumerWidget {
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  const EfbNavRail({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final themeMode = ref.watch(themeModeProvider);
    final monitorState = ref.watch(flightMonitorProvider);
    final bridgeStatus = SimBridgeLauncher.status.value;
    final leftInset = MediaQuery.paddingOf(context).left;

    return Container(
      width: 76.0 + leftInset,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          right: BorderSide(
            color: colors.dividerStrong.withValues(alpha: 0.6),
            width: 1.5,
          ),
        ),
      ),
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: 76,
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Phone landscape: drop the logo block and tighten gaps so all
              // destinations + utilities fit without scrolling.
              final short = constraints.maxHeight < 440;
              final gap = short ? 4.0 : 12.0;
              return SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
                    child: Column(
                      children: [
                        SizedBox(height: short ? 8 : 12),
                        if (!short) ...[
                          // Aircraft badge / App icon
                          Tooltip(
                            message:
                                'Concorde EFB ${ref.watch(appVersionProvider).value?.display ?? ''}'
                                    .trim(),
                            child: Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: colors.resultsBg,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: colors.dividerStrong.withValues(
                                    alpha: 0.8,
                                  ),
                                  width: 1.2,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.asset(
                                  'assets/app-icon.png',
                                  fit: BoxFit.cover,
                                  errorBuilder: (context, error, stackTrace) =>
                                      Icon(
                                        Icons.airplanemode_active,
                                        color: colors.accent,
                                        size: 26,
                                      ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          Divider(
                            color: colors.dividerStrong.withValues(alpha: 0.4),
                            height: 1,
                            indent: 14,
                            endIndent: 14,
                          ),
                          const SizedBox(height: 16),
                        ],

                        // Navigation Items
                        _NavRailItem(
                          icon: Icons.flight_takeoff,
                          label: 'PLAN',
                          isSelected: selectedIndex == 0,
                          onTap: () => onDestinationSelected(0),
                        ),
                        SizedBox(height: gap),
                        _NavRailItem(
                          icon: Icons.playlist_add_check,
                          label: 'CHECK',
                          isSelected: selectedIndex == 1,
                          onTap: () => onDestinationSelected(1),
                        ),
                        SizedBox(height: gap),
                        _NavRailItem(
                          icon: Icons.monitor_heart,
                          label: 'MONITOR',
                          isSelected: selectedIndex == 2,
                          onTap: () => onDestinationSelected(2),
                        ),
                        SizedBox(height: gap),
                        _NavRailItem(
                          icon: selectedIndex == 3
                              ? Icons.menu_book
                              : Icons.menu_book_outlined,
                          label: 'LOG',
                          isSelected: selectedIndex == 3,
                          onTap: () => onDestinationSelected(3),
                        ),

                        const Spacer(),

                        // SimConnect status indicator
                        _buildBridgeStatusIndicator(
                          context,
                          monitorState.isConnected,
                          bridgeStatus,
                        ),
                        SizedBox(height: short ? 0 : 8),

                        // Theme toggle
                        Tooltip(
                          message: themeMode == ThemeMode.dark
                              ? 'Light mode'
                              : 'Dark mode',
                          child: IconButton(
                            icon: Icon(
                              themeMode == ThemeMode.dark
                                  ? Icons.light_mode_outlined
                                  : Icons.dark_mode_outlined,
                              color: colors.textSecondary,
                              size: 20,
                            ),
                            onPressed: () =>
                                ref.read(themeModeProvider.notifier).toggle(),
                          ),
                        ),

                        // Utility / Settings menu
                        Tooltip(
                          message: 'EFB Settings & Links',
                          child: IconButton(
                            icon: Icon(
                              Icons.settings_outlined,
                              color: colors.textSecondary,
                              size: 20,
                            ),
                            onPressed: () => _showSettingsDialog(context),
                          ),
                        ),
                        SizedBox(height: short ? 4 : 12),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildBridgeStatusIndicator(
    BuildContext context,
    bool isConnected,
    SimBridgeStatus? bridgeStatus,
  ) {
    final colors = context.colors;
    Color dotColor;
    String tooltipMsg;

    if (isConnected) {
      dotColor = colors.success; // Green
      tooltipMsg = 'SimConnect Telemetry Online';
    } else if (bridgeStatus == SimBridgeStatus.started ||
        bridgeStatus == SimBridgeStatus.alreadyRunning) {
      dotColor = colors.mvfr; // Amber
      tooltipMsg = 'Bridge Running • Waiting on MSFS SimConnect';
    } else {
      dotColor = colors.textDim;
      tooltipMsg = 'Telemetry Disconnected';
    }

    return Tooltip(
      message: tooltipMsg,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: dotColor,
                boxShadow: isConnected
                    ? [
                        BoxShadow(
                          color: dotColor.withValues(alpha: 0.6),
                          blurRadius: 6,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showSettingsDialog(BuildContext context) {
    final colors = context.colors;
    showDialog(
      context: context,
      // Dim + blur the app behind so the dialog stands out.
      barrierColor: efbDialogBarrier(),
      builder: (context) => efbBlurredDialog(
        AlertDialog(
        // Scrolls when the screen is too short for all rows (phones in
        // landscape); the CLOSE button stays pinned underneath.
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.dividerStrong, width: 1.5),
        ),
        title: Row(
          children: [
            Icon(Icons.tune, color: colors.accent, size: 20),
            const SizedBox(width: 10),
            Text(
              'CONCORDE EFB SETTINGS',
              style: uiText(
                context,
                weight: FontWeight.w900,
                size: 15,
                color: colors.textPrimary,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Consumer(
              builder: (context, ref, _) => Text(
                'Version ${ref.watch(appVersionProvider).value?.display ?? '…'}',
                style: uiText(context, size: 12, color: colors.textDim),
              ),
            ),
            const SizedBox(height: 12),
            // Flight Monitor alert chimes: one chime per new alert.
            Consumer(
              builder: (context, ref, _) {
                final on = ref.watch(alertChimeProvider);
                final volume = ref.watch(alertChimeVolumeProvider);
                final chime = ref.read(alertChimeProvider.notifier);
                Widget test(String label, bool critical) => TextButton(
                  onPressed: on ? () => chime.preview(critical: critical) : null,
                  child: Text(
                    label,
                    style: uiText(
                      context,
                      size: 10,
                      weight: FontWeight.w800,
                      color: on
                          ? colors.accent
                          : colors.textDim.withValues(alpha: 0.4),
                    ),
                  ),
                );
                return Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  decoration: BoxDecoration(
                    color: colors.inputBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: colors.dividerStrong.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Icon(
                            on
                                ? (volume == 0
                                    ? Icons.volume_mute_outlined
                                    : Icons.volume_up_outlined)
                                : Icons.volume_off_outlined,
                            size: 16,
                            color: on ? colors.accent : colors.textDim,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Alert chimes',
                              style: uiText(
                                context,
                                size: 13,
                                color: colors.textPrimary,
                                weight: FontWeight.w600,
                              ),
                            ),
                          ),
                          test('WARNING', true),
                          test('CAUTION', false),
                          Switch(
                            value: on,
                            activeThumbColor: colors.accent,
                            onChanged: chime.setEnabled,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          children: [
                            Icon(
                              volume == 0
                                  ? Icons.volume_mute
                                  : volume < 0.5
                                      ? Icons.volume_down
                                      : Icons.volume_up,
                              size: 14,
                              color: on
                                  ? colors.textDim
                                  : colors.textDim.withValues(alpha: 0.3),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'VOLUME',
                              style: uiText(
                                context,
                                size: 10,
                                weight: FontWeight.w700,
                                color: on
                                    ? colors.textDim
                                    : colors.textDim.withValues(alpha: 0.3),
                                letterSpacing: 0.8,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 6,
                                  ),
                                  overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 14,
                                  ),
                                  activeTrackColor: on
                                      ? colors.accent
                                      : colors.textDim.withValues(alpha: 0.3),
                                  inactiveTrackColor: colors.dividerStrong
                                      .withValues(alpha: 0.4),
                                  thumbColor: on
                                      ? colors.accent
                                      : colors.textDim.withValues(alpha: 0.4),
                                  disabledActiveTrackColor: colors.textDim
                                      .withValues(alpha: 0.2),
                                  disabledInactiveTrackColor: colors
                                      .dividerStrong
                                      .withValues(alpha: 0.2),
                                  disabledThumbColor: colors.textDim
                                      .withValues(alpha: 0.3),
                                ),
                                child: Slider(
                                  value: volume,
                                  min: 0.0,
                                  max: 1.0,
                                  onChanged: on
                                      ? (v) => chime.setVolume(v)
                                      : null,
                                  onChangeEnd: (v) {
                                    if (on) chime.preview(critical: false);
                                  },
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 38,
                              child: Text(
                                '${(volume * 100).round()}%',
                                textAlign: TextAlign.right,
                                style: uiText(
                                  context,
                                  size: 11,
                                  weight: FontWeight.w700,
                                  color: on
                                      ? colors.accent
                                      : colors.textDim.withValues(alpha: 0.3),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            // Planning: short sectors flown low supersonic (default on).
            Consumer(
              builder: (context, ref, _) {
                final on = ref.watch(shortSectorSupersonicProvider);
                return Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  decoration: BoxDecoration(
                    color: colors.inputBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: colors.dividerStrong.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.speed,
                        size: 16,
                        color: on ? colors.accent : colors.textDim,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Supersonic on short sectors',
                              style: uiText(
                                context,
                                size: 13,
                                color: colors.textPrimary,
                                weight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Too short for Mach 2: plan the fastest Mach '
                              'the speed limit allows below FL410, not M0.95',
                              style: uiText(
                                context,
                                size: 11,
                                color: colors.textDim,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: on,
                        activeThumbColor: colors.accent,
                        onChanged: ref
                            .read(shortSectorSupersonicProvider.notifier)
                            .setEnabled,
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 14),
            Divider(height: 1, color: colors.dividerStrong.withValues(alpha: 0.6)),
            const SizedBox(height: 14),
            _SettingButton(
              icon: Icons.flight,
              label: 'Add Concorde Airframe to SimBrief',
              url: AppLinks.simbriefAirframe,
            ),
            const SizedBox(height: 8),
            _SettingButton(
              icon: Icons.history,
              label: 'View Changelog',
              url: AppLinks.changelog,
            ),
            const SizedBox(height: 8),
            _SettingButton(
              svgAsset: 'assets/discord_icon.svg',
              label: 'Join Discord Community',
              url: AppLinks.discord,
            ),
            const SizedBox(height: 8),
            _SettingButton(
              icon: Icons.star_border,
              label: 'Rate on Flightsim.to',
              url: AppLinks.flightsimTo,
            ),
            const SizedBox(height: 8),
            _SettingButton(
              icon: Icons.favorite_border,
              label: 'Support Development',
              url: AppLinks.donate,
            ),
            // Desktop only (same rule as the Monitor-tab invite).
            if (AndroidBetaPromptPolicy.platformEligible) ...[
              const SizedBox(height: 8),
              _SettingButton(
                icon: Icons.android,
                label: 'Join Android Beta Testing',
                onTap: () async => showAndroidBetaDialog(context),
              ),
            ],
            const SizedBox(height: 8),
            _SettingButton(
              icon: Icons.privacy_tip_outlined,
              label: 'Privacy Policy',
              url: AppLinks.privacy,
            ),
            // Only where Google's consent tool requires it (EEA/UK/CH on
            // mobile): lets the user change or withdraw ad consent.
            if (AdConsentService.privacyOptionsRequired.value) ...[
              const SizedBox(height: 8),
              _SettingButton(
                icon: Icons.tune,
                label: 'Ad Privacy Options',
                onTap: AdConsentService.showPrivacyOptions,
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              'CLOSE',
              style: uiText(
                context,
                weight: FontWeight.bold,
                color: colors.accent,
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _NavRailItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _NavRailItem({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const activeText = Color(0xFF101012);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          hoverColor: colors.resultsBg.withValues(alpha: 0.5),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: double.infinity,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isSelected ? colors.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: isSelected
                  ? Border.all(color: colors.accent, width: 1.0)
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 22,
                  color: isSelected ? activeText : colors.textSecondary,
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  textAlign: TextAlign.center,
                  style: uiText(
                    context,
                    size: 9.5,
                    weight: FontWeight.w900,
                    color: isSelected ? activeText : colors.textSecondary,
                    letterSpacing: 0.8,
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

class _SettingButton extends StatelessWidget {
  final IconData? icon;
  final String? svgAsset;
  final String label;
  final String? url;
  final Future<void> Function()? onTap;

  const _SettingButton({
    this.icon,
    this.svgAsset,
    required this.label,
    this.url,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: () async {
        if (onTap != null) {
          await onTap!();
          return;
        }
        final uri = Uri.parse(url!);
        try {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } catch (_) {
          try {
            await launchUrl(uri);
          } catch (_) {}
        }
      },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: colors.inputBg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: colors.dividerStrong.withValues(alpha: 0.5),
          ),
        ),
        child: Row(
          children: [
            if (icon != null)
              Icon(icon, size: 16, color: colors.accent)
            else if (svgAsset != null)
              SvgPicture.asset(
                svgAsset!,
                width: 16,
                height: 16,
                colorFilter: ColorFilter.mode(colors.accent, BlendMode.srcIn),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: uiText(
                  context,
                  size: 12,
                  weight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
            ),
            Icon(Icons.open_in_new, size: 14, color: colors.textDim),
          ],
        ),
      ),
    );
  }
}
