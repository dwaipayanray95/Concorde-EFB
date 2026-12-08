import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../providers/efb_providers.dart';
import '../../../widgets/efb_card.dart';
import '../../../widgets/efb_dialog_backdrop.dart';
import '../../../widgets/efb_text_field.dart';
import '../../../core/app_colors.dart';
import '../../../core/ui_text.dart';
import '../../../core/concorde_logic.dart';
import '../../../services/simbrief_service.dart';
import '../../../services/flight_plan_import_service.dart';
import '../../../models/airport.dart';
import '../../../models/concorde_models.dart';
import '../../../core/route_math.dart';

/// FLIGHT PLAN card: three ways to load a plan -- SimBrief import, a
/// dropped .pln/route-XML file, or hand-typed route -- plus the
/// callsign/registration/passenger chips and route/distance summary row.
class FlightPlanSection extends ConsumerWidget {
  const FlightPlanSection({super.key});

  /// Applies a parsed plan to the shared providers and, when both airports
  /// resolve in the offline database, fills in a great-circle distance so
  /// the card is never left showing a stale/default figure after import.
  void _applyParsedPlan(
    WidgetRef ref,
    ParsedFlightPlan plan,
    FlightPlanSource source,
  ) {
    ref.read(departureIcaoProvider.notifier).set(plan.departureIcao);
    ref.read(arrivalIcaoProvider.notifier).set(plan.arrivalIcao);
    ref.invalidate(departureMetarFutureProvider);
    ref.invalidate(arrivalMetarFutureProvider);
    // A plan without an alternate clears the previous flight's, so its
    // alternate fuel doesn't linger in the reserves.
    ref.read(alternateIcaoProvider.notifier).set(plan.alternateIcao ?? '');
    ref
        .read(simbriefRouteProvider.notifier)
        .set(plan.route.isEmpty ? '--' : plan.route);
    ref.read(flightPlanSourceProvider.notifier).set(source);
    ref.read(checklistProvider.notifier).resetAll();
    // Extra fuel is a per-flight top-up; a new plan starts without it
    // (taxi/contingency/reserve are preferences and stay).
    ref.invalidate(extraFuelProvider);
    // Flight identity, only when the file carries it.
    if (plan.callSign != null) {
      ref.read(callSignProvider.notifier).set(plan.callSign!);
    }
    if (plan.registration != null) {
      ref.read(registrationProvider.notifier).set(plan.registration!);
    }
    if (plan.paxCount != null) {
      ref.read(paxCountProvider.notifier).set(plan.paxCount!);
    }

    final db = ref.read(airportDbProvider).value;
    final dep = db?.airports[plan.departureIcao];
    final arr = db?.airports[plan.arrivalIcao];

    // Departure deliberately stays on the longest runway (Concorde is
    // takeoff-length limited); the pilot can still pick another one.
    _applyArrivalRunway(ref, arr, plan.arrivalRunway);

    ref
        .read(plannedRouteProvider.notifier)
        .set(
          PlannedRoute(
            departureIcao: plan.departureIcao,
            arrivalIcao: plan.arrivalIcao,
            fixes: plan.fixes,
          ),
        );

    // Files and hand-typed routes have no procedure geometry, so the SID /
    // STAR track miles are typical allowances.
    const terminal = TerminalAllowance();
    ref.read(terminalAllowanceProvider.notifier).set(terminal);

    if (dep != null && arr != null) {
      // Fuel is planned on the distance actually flown: the sum of the
      // route legs plus the SID / STAR allowances when the plan has fix
      // coordinates, otherwise the great circle plus airway inefficiency
      // and the same allowances.
      final routeNm = plan.fixes.isNotEmpty
          ? RouteMath.polylineNm([
                  RoutePoint(dep.icao, dep.lat, dep.lon),
                  ...plan.fixes,
                  RoutePoint(arr.icao, arr.lat, arr.lon),
                ]) +
                terminal.totalNm
          : ConcordeLogic.estimatedRouteDistanceNm(
              ConcordeLogic.greatCircleNM(dep.lat, dep.lon, arr.lat, arr.lon),
            );
      ref.read(plannedDistanceProvider.notifier).set(routeNm);
      ref
          .read(cruiseFLProvider.notifier)
          .autoPlan(
            routeNm,
            sourceFl: plan.cruiseAltFt == null ? null : plan.cruiseAltFt! / 100,
            direction: ConcordeLogic.inferDirectionEW(
              dep.lat,
              dep.lon,
              arr.lat,
              arr.lon,
            ),
          );
    }
  }

  /// Selects the planned arrival runway only if it exists in the airport
  /// database -- an unknown id would break the runway dropdown. Otherwise
  /// the arrival runway provider keeps its longest-runway default.
  static void _applyArrivalRunway(WidgetRef ref, Airport? arr, String? rwy) {
    if (rwy == null || rwy.isEmpty) return;
    final match = _findMatchingRunwayId(arr?.runways, rwy);
    if (match != null) ref.read(arrivalRunwayIdProvider.notifier).set(match);
  }

  static String? _findMatchingRunwayId(List<dynamic>? runways, String rwyId) {
    if (runways == null || runways.isEmpty) return null;
    final target = rwyId.toUpperCase().replaceAll('RW', '').trim();
    for (final r in runways) {
      final id = (r.id as String).toUpperCase();
      if (id == target || id.padLeft(3, '0') == target.padLeft(3, '0')) {
        return r.id as String;
      }
    }
    // Also try matching without leading zeros (e.g. "05L" vs "5L")
    final strippedTarget = target.replaceFirst(RegExp(r'^0+'), '');
    for (final r in runways) {
      final id = (r.id as String).toUpperCase();
      final strippedId = id.replaceFirst(RegExp(r'^0+'), '');
      if (strippedId == strippedTarget) {
        return r.id as String;
      }
    }
    return null;
  }

  /// SimBrief JSON turns empty XML elements into `{}`, so only accept
  /// real strings/numbers.
  static String _str(dynamic v) =>
      v is String ? v.trim() : (v is num ? '$v' : '');

  /// Applies a SimBrief OFP. Distance, FL and alternate go in first so a
  /// later failure can never leave the previous flight's fuel figures.
  void _applySimBrief(WidgetRef ref, Map<String, dynamic> ofp) {
    Map g(String k) => ofp[k] is Map ? ofp[k] as Map : const {};
    final general = g('general'), origin = g('origin'), dest = g('destination');
    final depIcao = _str(origin['icao_code']).toUpperCase();
    final arrIcao = _str(dest['icao_code']).toUpperCase();
    // SimBrief returns a list when several alternates are planned.
    final rawAlt = ofp['alternate'];
    final alt = rawAlt is List
        ? (rawAlt.isNotEmpty && rawAlt.first is Map ? rawAlt.first as Map : null)
        : (rawAlt is Map ? rawAlt : null);
    // route_distance is the flown route distance (SID/airways/STAR).
    final routeNm = double.tryParse(_str(general['route_distance'])) ?? 0.0;

    ref.read(plannedDistanceProvider.notifier).set(routeNm);
    ref.read(alternateIcaoProvider.notifier).set(_str(alt?['icao_code']));
    // Set after the ICAO, which clears it.
    ref
        .read(alternateRouteDistanceProvider.notifier)
        .set(double.tryParse(_str(alt?['distance'])));
    if (routeNm > 0) {
      final sbFt = double.tryParse(_str(general['initial_altitude']));
      final oLat = double.tryParse(_str(origin['pos_lat']));
      final oLon = double.tryParse(_str(origin['pos_long']));
      final dLat = double.tryParse(_str(dest['pos_lat']));
      final dLon = double.tryParse(_str(dest['pos_long']));
      final dir = (oLat != null && oLon != null && dLat != null && dLon != null)
          ? ConcordeLogic.inferDirectionEW(oLat, oLon, dLat, dLon)
          : ref.read(flightDirectionProvider);
      ref
          .read(cruiseFLProvider.notifier)
          .autoPlan(
            routeNm,
            sourceFl: sbFt == null ? null : sbFt / 100,
            direction: dir,
          );
    }
    final navlog = SimBriefService.navlogRoute(ofp);
    ref
        .read(plannedRouteProvider.notifier)
        .set(
          PlannedRoute(
            departureIcao: depIcao,
            arrivalIcao: arrIcao,
            fixes: navlog.fixes,
            arrival: navlog.arrival,
          ),
        );
    // SimBrief's navlog gives every leg's real distance, SID / STAR / final
    // approach included, so nothing needs estimating. Only an OFP without
    // leg distances falls back to the typical allowances.
    final hasLegs =
        navlog.fixes.isNotEmpty &&
        navlog.arrival?.legNm != null &&
        navlog.fixes.every((f) => f.legNm != null);
    ref
        .read(terminalAllowanceProvider.notifier)
        .set(hasLegs ? TerminalAllowance.none : const TerminalAllowance());
    final callSign = _str(general['atc_callsign']).isNotEmpty
        ? _str(general['atc_callsign'])
        : _str(g('atc')['callsign']);
    ref.read(callSignProvider.notifier).set(callSign.isEmpty ? '--' : callSign);
    final reg = _str(g('aircraft')['reg']);
    ref.read(registrationProvider.notifier).set(reg.isEmpty ? '--' : reg);
    ref
        .read(paxCountProvider.notifier)
        .set((int.tryParse(_str(g('weights')['pax_count'])) ?? 100).clamp(0, 100));
    final route = _str(general['route']);
    ref.read(simbriefRouteProvider.notifier).set(route.isEmpty ? '--' : route);
    ref.read(flightPlanSourceProvider.notifier).set(FlightPlanSource.simbrief);
    ref.read(simbriefLoadedProvider.notifier).set(true);
    ref.read(checklistProvider.notifier).resetAll();
    // Extra fuel is a per-flight top-up; a new plan starts without it
    // (taxi/contingency/reserve are preferences and stay).
    ref.invalidate(extraFuelProvider);

    // Airports last: these kick off runway/METAR re-evaluation.
    ref.read(departureIcaoProvider.notifier).set(depIcao);
    ref.read(arrivalIcaoProvider.notifier).set(arrIcao);
    ref.invalidate(departureMetarFutureProvider);
    ref.invalidate(arrivalMetarFutureProvider);
    _applyArrivalRunway(
      ref,
      ref.read(arrAirportProvider),
      _str(dest['plan_rwy']),
    );
  }

  Future<void> _importFile(BuildContext context, WidgetRef ref) async {
    final colors = context.colors;
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['pln', 'vfp', 'xml', 'fpl'],
      );
      if (picked == null) return;

      final bytes = await picked.readAsBytes();
      final content = FlightPlanImportService.decodeFile(bytes);
      final plan = FlightPlanImportService.parseAnyXml(content);

      if (plan == null) {
        if (context.mounted) {
          _showSnack(
            context,
            'Could not find a route in "${picked.name}" -- unrecognized format.',
            colors.error,
          );
        }
        return;
      }

      _applyParsedPlan(ref, plan, FlightPlanSource.file);
      if (context.mounted) {
        _showSnack(
          context,
          'Flight plan imported from ${picked.name}.',
          colors.success,
        );
      }
    } catch (e) {
      if (context.mounted) {
        _showSnack(context, 'File import failed: $e', colors.error);
      }
    }
  }

  void _showSnack(BuildContext context, String text, Color background) {
    final colors = context.colors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text, style: uiText(context, color: Colors.white)),
        behavior: SnackBarBehavior.floating,
        backgroundColor:
            background == colors.success || background == colors.error
            ? background
            : colors.surface,
      ),
    );
  }

  /// Labelled text box bound directly to [ctl]. (EfbTextField resets itself
  /// to its initial value on blur, which would discard edits in a dialog
  /// that never rebuilds.)
  static Widget _manualField(
    BuildContext context,
    AppColors colors,
    String label,
    TextEditingController ctl, {
    bool caps = false,
    TextInputType? keyboardType,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: uiText(
            context,
            color: colors.textSecondary,
            size: 11,
            weight: FontWeight.bold,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            color: colors.inputBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: colors.dividerStrong.withValues(alpha: 0.8),
              width: 1.2,
            ),
          ),
          child: TextField(
            controller: ctl,
            keyboardType: keyboardType,
            textCapitalization: caps
                ? TextCapitalization.characters
                : TextCapitalization.none,
            cursorColor: colors.accent,
            style: uiText(
              context,
              color: colors.textPrimary,
              weight: FontWeight.bold,
              size: 15,
            ),
            decoration: const InputDecoration(
              border: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openManualEntry(BuildContext context, WidgetRef ref) async {
    final colors = context.colors;
    final depCtl = TextEditingController(text: ref.read(departureIcaoProvider));
    final arrCtl = TextEditingController(text: ref.read(arrivalIcaoProvider));
    final altCtl = TextEditingController(text: ref.read(alternateIcaoProvider));
    final routeCtl = TextEditingController(
      text: ref.read(simbriefRouteProvider) == '--'
          ? ''
          : ref.read(simbriefRouteProvider),
    );

    String idOrEmpty(String v) => v == '--' ? '' : v;
    final csCtl = TextEditingController(
      text: idOrEmpty(ref.read(callSignProvider)),
    );
    final regCtl = TextEditingController(
      text: idOrEmpty(ref.read(registrationProvider)),
    );
    final paxCtl = TextEditingController(
      text: '${ref.read(paxCountProvider)}',
    );

    final applied = await showDialog<bool>(
      context: context,
      barrierColor: efbDialogBarrier(),
      builder: (dialogContext) => efbBlurredDialog(AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.dividerStrong, width: 1.5),
        ),
        title: Text(
          'MANUAL ROUTE ENTRY',
          style: uiText(
            dialogContext,
            color: colors.textPrimary,
            weight: FontWeight.w900,
            size: 16,
            letterSpacing: 1.5,
          ),
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _manualField(dialogContext, colors, 'DEPARTURE ICAO', depCtl, caps: true,),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _manualField(dialogContext, colors, 'ARRIVAL ICAO', arrCtl, caps: true,),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _manualField(dialogContext, colors, 'ALTERNATE ICAO (OPTIONAL)', altCtl, caps: true,),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      flex: 5,
                      child: _manualField(dialogContext, colors, 'CALL SIGN', csCtl, caps: true,),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 5,
                      child: _manualField(dialogContext, colors, 'REGISTRATION', regCtl, caps: true,),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: _manualField(dialogContext, colors, 'PAX', paxCtl, keyboardType: TextInputType.number,),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'ROUTE (PASTE OR TYPE)',
                  style: uiText(
                    dialogContext,
                    color: colors.textSecondary,
                    size: 11,
                    weight: FontWeight.bold,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  decoration: BoxDecoration(
                    color: colors.inputBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.dividerStrong, width: 1.5),
                  ),
                  child: TextField(
                    controller: routeCtl,
                    maxLines: 3,
                    textCapitalization: TextCapitalization.characters,
                    style: uiText(
                      dialogContext,
                      color: colors.textPrimary,
                      weight: FontWeight.bold,
                      size: 14,
                    ),
                    decoration: InputDecoration(
                      hintText: 'e.g. DVR KONAN UL9 KOK UN57 REMBA ...',
                      hintStyle: uiText(
                        dialogContext,
                        color: colors.textDim,
                        size: 13,
                      ),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              'CANCEL',
              style: uiText(
                dialogContext,
                color: colors.textDim,
                weight: FontWeight.bold,
              ),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              // Pre-parse the route in case the user pasted the entire route
              // (including DEP/ARR ICAOs) directly into the route field.
              final preParsed = FlightPlanImportService.parseManualRoute(
                routeCtl.text,
                defaultDep: depCtl.text,
                defaultArr: arrCtl.text,
                defaultAlt: altCtl.text,
              );
              final dep = preParsed.departureIcao.trim().toUpperCase();
              final arr = preParsed.arrivalIcao.trim().toUpperCase();
              if (dep.length != 4 || arr.length != 4) {
                _showSnack(
                  dialogContext,
                  'Departure and arrival need valid 4-letter ICAO codes.',
                  colors.error,
                );
                return;
              }
              depCtl.text = dep;
              arrCtl.text = arr;
              Navigator.of(dialogContext).pop(true);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.accent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text(
              'APPLY',
              style: uiText(
                dialogContext,
                color: Colors.white,
                weight: FontWeight.bold,
              ),
            ),
          ),
        ],
      )),
    );

    if (applied == true) {
      final parsed = FlightPlanImportService.parseManualRoute(
        routeCtl.text,
        defaultDep: depCtl.text,
        defaultArr: arrCtl.text,
        defaultAlt: altCtl.text,
      );
      _applyParsedPlan(ref, parsed, FlightPlanSource.manual);
      // Flight identity typed in the dialog (blank clears a previous one).
      final cs = csCtl.text.trim().toUpperCase();
      final reg = regCtl.text.trim().toUpperCase();
      ref.read(callSignProvider.notifier).set(cs.isEmpty ? '--' : cs);
      ref.read(registrationProvider.notifier).set(reg.isEmpty ? '--' : reg);
      ref
          .read(paxCountProvider.notifier)
          .set((int.tryParse(paxCtl.text.trim()) ?? 100).clamp(0, 100));
      if (context.mounted) {
        _showSnack(context, 'Route applied manually.', colors.success);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final isLoading = ref.watch(simbriefLoadingProvider);
    final source = ref.watch(flightPlanSourceProvider);

    // VATSIM-chart-style route: DEP/RWY ...enroute... ARR/RWY, so it can be
    // pasted straight into the MSFS world map flight planner.
    final rawRoute = ref.watch(simbriefRouteProvider);
    final depIcao = ref.watch(departureIcaoProvider);
    final arrIcao = ref.watch(arrivalIcaoProvider);
    final depRwy = ref.watch(departureRunwayIdProvider);
    final arrRwy = ref.watch(arrivalRunwayIdProvider);
    final hasRoute = rawRoute.isNotEmpty && rawRoute != '--';
    final dep = depIcao.isEmpty
        ? ''
        : (depRwy.isEmpty ? depIcao : '$depIcao/$depRwy');
    final arr = arrIcao.isEmpty
        ? ''
        : (arrRwy.isEmpty ? arrIcao : '$arrIcao/$arrRwy');
    final msfsRoute = [
      if (dep.isNotEmpty) dep,
      if (hasRoute) rawRoute,
      if (arr.isNotEmpty) arr,
    ].join(' ');

    return EfbCard(
      title: 'FLIGHT PLAN',
      icon: Icons.map_outlined,
      showHeader: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          final simbriefField = EfbTextField(
            label: 'SIMBRIEF USERNAME / ID (OPTIONAL)',
            showLabel: false,
            initialValue: ref.watch(simbriefUserProvider),
            onChanged: (v) => ref.read(simbriefUserProvider.notifier).set(v),
            placeholder: 'SimBrief username / ID',
          );
          final importButtons = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ImportButton(
                icon: Icons.cloud_download_outlined,
                loading: isLoading,
                tooltip: 'SimBrief: Fetch latest OFP',
                onPressed: isLoading
                    ? null
                    : () async {
                        final user = ref.read(simbriefUserProvider);
                        if (user.isEmpty) return;
                        ref.read(simbriefLoadingProvider.notifier).set(true);
                        try {
                          final ofp = await SimBriefService().fetchLatestOFP(
                            user,
                          );
                          if (ofp != null) {
                            try {
                              _applySimBrief(ref, ofp);
                            } catch (e) {
                              if (context.mounted) {
                                _showSnack(
                                  context,
                                  'SimBrief import incomplete: $e',
                                  colors.error,
                                );
                              }
                            }
                          } else if (context.mounted) {
                            _showSnack(
                              context,
                              'SimBrief import failed. Check your username/ID and internet connection.',
                              colors.error,
                            );
                          }
                        } finally {
                          ref.read(simbriefLoadingProvider.notifier).set(false);
                        }
                      },
              ),
              const SizedBox(width: 8),
              _ImportButton(
                icon: Icons.upload_file_outlined,
                tooltip: 'File: Import PLN / VFP (vPilot) / XML / FPL route',
                onPressed: () => _importFile(context, ref),
              ),
              const SizedBox(width: 8),
              _ImportButton(
                icon: Icons.edit_note_outlined,
                tooltip: 'Manual: Enter ICAO & route string',
                onPressed: () => _openManualEntry(context, ref),
              ),
            ],
          );
          final routeChip = InkWell(
            onTap: () {
              if (msfsRoute.isNotEmpty) {
                Clipboard.setData(ClipboardData(text: msfsRoute));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'Route copied to clipboard!',
                      style: uiText(context, color: Colors.white),
                    ),
                    behavior: SnackBarBehavior.floating,
                    backgroundColor: colors.surface,
                  ),
                );

                showDialog(
                  context: context,
                  builder: (context) => AlertDialog(
                    backgroundColor: colors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: colors.dividerStrong, width: 1.5),
                    ),
                    title: Text(
                      'FULL ROUTE',
                      style: uiText(
                        context,
                        color: colors.textPrimary,
                        weight: FontWeight.w900,
                        size: 16,
                        letterSpacing: 1.5,
                      ),
                    ),
                    content: SingleChildScrollView(
                      child: SelectableText(
                        msfsRoute,
                        style: uiText(
                          context,
                          color: colors.textSecondary,
                          size: 14,
                          height: 1.5,
                        ),
                      ),
                    ),
                    actions: [
                      TextButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: msfsRoute));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Route copied to clipboard!',
                                style: uiText(context, color: Colors.white),
                              ),
                              behavior: SnackBarBehavior.floating,
                              backgroundColor: colors.surface,
                            ),
                          );
                        },
                        icon: Icon(
                          Icons.copy_all,
                          size: 16,
                          color: colors.accent,
                        ),
                        label: Text(
                          'COPY',
                          style: uiText(
                            context,
                            color: colors.accent,
                            weight: FontWeight.bold,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(
                          'CLOSE',
                          style: uiText(
                            context,
                            color: colors.textDim,
                            weight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }
            },
            mouseCursor: SystemMouseCursors.click,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: colors.inputBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(Icons.route, color: colors.textDim, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      msfsRoute.isEmpty ? '--' : msfsRoute,
                      overflow: TextOverflow.ellipsis,
                      style: uiText(
                        context,
                        color: msfsRoute.isEmpty
                            ? colors.textDim
                            : colors.textPrimary,
                        size: 13,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (source != FlightPlanSource.none) ...[
                    const SizedBox(width: 10),
                    _sourceBadge(context, source),
                  ],
                  const SizedBox(width: 10),
                  Icon(
                    Icons.copy_all,
                    color: msfsRoute.isEmpty
                        ? colors.textDim.withValues(alpha: 0.5)
                        : colors.accent,
                    size: 16,
                  ),
                ],
              ),
            ),
          );
          if (wide) {
            return Row(
              children: [
                Expanded(flex: 2, child: simbriefField),
                const SizedBox(width: 10),
                importButtons,
                const SizedBox(width: 16),
                Expanded(flex: 5, child: routeChip),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: simbriefField),
                  const SizedBox(width: 10),
                  importButtons,
                ],
              ),
              const SizedBox(height: 10),
              routeChip,
            ],
          );
        },
      ),
    );
  }

  Widget _sourceBadge(BuildContext context, FlightPlanSource source) {
    final colors = context.colors;
    final label = switch (source) {
      FlightPlanSource.simbrief => 'SIMBRIEF',
      FlightPlanSource.file => 'FILE IMPORT',
      FlightPlanSource.manual => 'MANUAL',
      FlightPlanSource.none => '',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colors.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.accent.withValues(alpha: 0.4)),
      ),
      child: Text(
        'SOURCE: $label',
        style: uiText(
          context,
          color: colors.accent,
          size: 9,
          weight: FontWeight.bold,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

class _ImportButton extends StatelessWidget {
  final IconData? icon;
  final bool loading;
  final String tooltip;
  final VoidCallback? onPressed;

  const _ImportButton({
    this.icon,
    this.loading = false,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 250),
      textStyle: uiText(
        context,
        size: 11,
        weight: FontWeight.bold,
        color: Colors.white,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.dividerStrong, width: 1),
      ),
      child: SizedBox(
        height: 48,
        width: 48,
        child: ElevatedButton(
          onPressed: onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: colors.accent,
            foregroundColor: const Color(0xFF090B10),
            disabledBackgroundColor: colors.accent.withValues(alpha: 0.35),
            elevation: 0,
            padding: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: loading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFF090B10),
                  ),
                )
              : Icon(icon, size: 20),
        ),
      ),
    );
  }
}
