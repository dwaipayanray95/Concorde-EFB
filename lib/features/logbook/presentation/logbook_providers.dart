import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/concorde_logic.dart';
import '../../../models/concorde_models.dart';
import '../../../models/airport.dart';
import '../../../providers/efb_providers.dart';
import '../../flight_monitor/presentation/controllers/live_alerts_provider.dart';
import '../../flight_monitor/presentation/controllers/telemetry_provider.dart';
import '../../flight_monitor/data/models/telemetry_model.dart';
import '../data/flight_log.dart';
import '../data/logbook_repository.dart';
import '../domain/flight_tracker.dart';
import '../domain/log_migrations.dart';

final logbookRepositoryProvider = Provider((ref) => LogbookRepository());

/// Flight logging runs on the sim PC only (Windows); remote clients sync via [LogbookSyncNotifier].
final loggingEnabledProvider = Provider<bool>(
  (ref) => defaultTargetPlatform == TargetPlatform.windows,
);

class LogbookNotifier extends AsyncNotifier<List<FlightLog>> {
  LogbookRepository get _repo => ref.read(logbookRepositoryProvider);

  @override
  Future<List<FlightLog>> build() async {
    final logging = ref.watch(loggingEnabledProvider);
    if (logging) _watchDir();
    final logs = await _repo.list();
    if (!logging) return logs;
    // Older versions saved a log at engine start and never removed it when
    // the engines stopped before takeoff, leaving empty "flights". The
    // tracker now only saves once airborne, so any log without a takeoff on
    // the sim PC is one of those leftovers.
    final junk = logs.where((l) => l.takeoff == null).toList();
    for (final l in junk) {
      try {
        await _repo.delete(l.id);
      } catch (_) {}
    }
    // One-time fixes from the track: distance / supersonic / reheat time
    // on sim time, and fuel from total weight (see log_migrations.dart).
    final now = DateTime.now().toUtc();
    final out = <FlightLog>[];
    for (final l in logs) {
      if (l.takeoff == null) continue;
      final s = recomputeStatsFromTrack(l, now);
      final f = recomputeFuelFromWeight(s ?? l, now);
      final fixed = f ?? s;
      if (fixed != null) {
        try {
          await _repo.save(fixed);
          out.add(fixed);
          continue;
        } catch (_) {}
      }
      out.add(l);
    }
    return out;
  }

  /// Desktop: the bridge writes logs the phone edited straight into the
  /// folder, so pick those up (debounced). Best effort -- watch() can throw
  /// or be unsupported on some filesystems.
  void _watchDir() {
    StreamSubscription<FileSystemEvent>? sub;
    Timer? debounce;
    ref.onDispose(() {
      debounce?.cancel();
      sub?.cancel();
    });
    () async {
      try {
        final dir = await _repo.directory();
        if (!ref.mounted) return;
        sub = dir.watch().listen((_) {
          debounce?.cancel();
          debounce = Timer(const Duration(milliseconds: 500), () {
            if (ref.mounted) unawaited(refresh());
          });
        }, onError: (_) {});
      } catch (_) {}
    }();
  }

  Future<void> refresh() async => state = AsyncData(await _repo.list());

  Future<void> upsert(FlightLog log) async {
    await _repo.save(log);
    final all = [
      log,
      for (final l in state.value ?? const <FlightLog>[])
        if (l.id != log.id) l,
    ]..sort((a, b) => b.blockOut.compareTo(a.blockOut));
    state = AsyncData(all);
  }

  Future<void> delete(String id) async {
    await _repo.delete(id);
    state = AsyncData([
      for (final l in state.value ?? const <FlightLog>[])
        if (l.id != id) l,
    ]);
  }

  Future<void> setNotes(String id, String notes) async {
    final log = state.value?.where((l) => l.id == id).firstOrNull;
    if (log == null) return;
    await upsert(log.copyWith(notes: notes, updatedAt: DateTime.now().toUtc()));
  }
}

final logbookProvider = AsyncNotifierProvider<LogbookNotifier, List<FlightLog>>(
  LogbookNotifier.new,
);

/// Feeds live telemetry to a [FlightTracker] and saves the log at each
/// milestone, so a crash never loses a flight. State = latest touchdown
/// (for a future UI pill); null until one happens / after a go-around.
class FlightTrackerNotifier extends Notifier<FlightLog?> {
  final _tracker = FlightTracker();

  /// In flight the log is also saved every [checkpointEvery], so closing
  /// the app or a crash mid-flight loses at most that much of the track.
  static const checkpointEvery = Duration(minutes: 2);
  DateTime? _lastSave;

  @override
  FlightLog? build() {
    if (!ref.watch(loggingEnabledProvider)) return null;
    ref.listen(flightMonitorProvider, (_, next) {
      final t = next.currentTelemetry;
      if (t != null) _feed(t);
    });
    return null;
  }

  void _feed(TelemetryModel t) {
    final now = DateTime.now().toUtc();
    final ev = _tracker.update(t, now, _context(t));
    if (ev == TrackerEvent.discarded) {
      final id = _tracker.discardedId;
      if (id != null) unawaited(ref.read(logbookProvider.notifier).delete(id));
      return;
    }
    if (ev == null) {
      _checkpoint(now);
      return;
    }
    final log = _tracker.current;
    if (log == null) return;
    if (ev == TrackerEvent.touchdown) state = log;
    if (ev == TrackerEvent.goAround) state = null;
    // Only flights that actually left the ground are logged: engine starts
    // and taxi-only sessions never reach the logbook.
    if (log.takeoff != null) {
      _lastSave = now;
      unawaited(ref.read(logbookProvider.notifier).upsert(log));
    }
  }

  @visibleForTesting
  static bool checkpointDue(DateTime? lastSave, DateTime now) =>
      lastSave == null || now.difference(lastSave) >= checkpointEvery;

  /// Periodic save between milestones, from takeoff until block-in.
  void _checkpoint(DateTime now) {
    if (!checkpointDue(_lastSave, now)) return;
    final log = _tracker.current;
    if (log == null || log.takeoff == null || log.blockIn != null) return;
    _lastSave = now;
    unawaited(
      ref.read(logbookProvider.notifier).upsert(log.copyWith(updatedAt: now)),
    );
  }

  /// Planner fuel snapshot (see `TrackerContext.fuelPlan`).
  Map<String, dynamic> _fuelPlan(CruiseMissionProfile m) {
    final b = ref.read(fuelBreakdownProvider);
    final w = ref.read(weightsProvider);
    int r(double v) => v.round();
    double h(double v) => double.parse(v.toStringAsFixed(3));
    return {
      'distanceNm': r(ref.read(plannedDistanceProvider)),
      'selectedFl': m.selectedCruiseFl,
      'targetFl': m.targetCruiseFl,
      'supersonic': m.supersonic,
      'lowSupersonic': m.lowSupersonic,
      'cruiseMach': double.parse(m.cruiseMach.toStringAsFixed(2)),
      'climbKg': r(m.climbKg),
      'climbH': h(m.climb.timeH),
      'climbNm': r(m.climb.distNm),
      'accelKg': r(m.accelKg),
      'accelH': h(m.accel.timeH),
      'accelNm': r(m.accel.distNm),
      'cruiseKg': r(m.cruiseKg),
      'cruiseH': h(m.cruise.timeH),
      'cruiseNm': r(m.cruise.distNm),
      'descentKg': r(m.descentKg),
      'descentH': h(m.descent.timeH),
      'descentNm': r(m.descent.distNm),
      'tripKg': r(m.tripKg),
      'timeH': h(m.totalTimeH),
      'taxiKg': r(b.taxiKg),
      'contingencyKg': r(b.contingencyKg),
      'alternateKg': r(b.alternateKg),
      'finalReserveKg': r(b.finalReserveKg),
      'blockKg': r(b.blockKg),
      'towKg': r(w.tow),
      'lwKg': r(w.lw),
      // Forecast wind the plan used, and the same plan in still air, so a
      // logged flight can be checked against both.
      'windsKt': {
        for (final e in m.winds.toJson().entries) e.key: e.value.round(),
      },
      'avgHeadwindKt': m.avgHeadwindKt.round(),
      ...() {
        final still = ConcordeLogic.buildCruiseMissionProfile(
          ref.read(plannedDistanceProvider),
          ref.read(cruiseFLProvider),
          towKg: w.tow,
          lowSupersonic: m.lowSupersonic,
        );
        return {
          'tripKgNoWind': r(still.tripKg),
          'timeHNoWind': h(still.totalTimeH),
        };
      }(),
    };
  }

  TrackerContext _context(TelemetryModel t) {
    final db = ref.read(airportDbProvider).value;
    final mission = ref.read(missionProfileProvider);
    return TrackerContext(
      callSign: ref.read(callSignProvider),
      registration: ref.read(registrationProvider),
      plannedDep: ref.read(departureIcaoProvider),
      plannedArr: ref.read(arrivalIcaoProvider),
      alternate: ref.read(alternateIcaoProvider),
      planSource: ref.read(flightPlanSourceProvider).name,
      plannedTimeH: mission.totalTimeH,
      plannedTripKg: mission.tripKg,
      cruiseFl: ref.read(cruiseFLProvider),
      finalReserveKg: ref.read(fuelBreakdownProvider).finalReserveKg,
      zfwKg: ref.read(weightsProvider).zfw,
      alertTexts: [for (final a in ref.read(liveAlertsProvider)) a.text],
      fuelPlan: _fuelPlan(mission),
      takeoffPlan: _plan(
        icao: ref.read(departureIcaoProvider),
        runway: ref.read(departureRunwayProvider),
        metar: ref.read(departureMetarFutureProvider).value,
        f: ref.read(takeoffFeasibilityProvider),
        weightKg: ref.read(weightsProvider).tow,
        extra: () {
          final s = ref.read(takeoffSpeedsProvider);
          return {
            'reheat': ref.read(useReheatTakeoffProvider),
            'v1': s.v1,
            'vr': s.vr,
            'v2': s.v2,
          };
        }(),
      ),
      landingPlan: _plan(
        icao: ref.read(arrivalIcaoProvider),
        runway: ref.read(arrivalRunwayProvider),
        metar: ref.read(arrivalMetarFutureProvider).value,
        f: ref.read(landingFeasibilityProvider),
        weightKg: ref.read(weightsProvider).lw,
        extra: () {
          final s = ref.read(landingSpeedsProvider);
          return {'vref': s.vref, 'vtt': s.vtt, 'vapp': s.vapp};
        }(),
      ),
      nearestAirport: (lat, lon) {
        String? best;
        var bestNm = 10.0;
        for (final a in db?.airports.values ?? const <Airport>[]) {
          if ((a.lat - lat).abs() > 0.5) continue;
          final nm = ConcordeLogic.greatCircleNM(lat, lon, a.lat, a.lon);
          if (nm < bestNm) {
            bestNm = nm;
            best = a.icao;
          }
        }
        return best;
      },
    );
  }
}

/// Planner snapshot stored with the measured takeoff / landing roll.
Map<String, dynamic> _plan({
  required String icao,
  required Runway? runway,
  required String? metar,
  required RunwayFeasibility? f,
  required double weightKg,
  Map<String, dynamic> extra = const {},
}) => {
  'icao': icao,
  'runway': runway?.id,
  'runwayLengthM': runway?.lengthM,
  'runwayHeading': runway?.heading,
  'elevationFt': runway?.elevationFt,
  'metar': metar,
  'plannedWeightKg': weightKg.round(),
  'baseRequiredM': f?.baseRequiredLengthMEst.round(),
  'requiredM': f?.requiredLengthMEst.round(),
  'correctionFactor': f?.correctionFactor,
  'breakdown': f?.correctionBreakdownPct,
  'inputs': f?.correctionInputs,
  'condition': f?.condition.name,
  'feasible': f?.feasible,
  'marginal': f?.marginal,
  ...extra,
};

final flightTrackerProvider =
    NotifierProvider<FlightTrackerNotifier, FlightLog?>(
      FlightTrackerNotifier.new,
    );
