import 'dart:math' as math;

import '../models/concorde_models.dart';
import 'concorde_logic.dart';

/// Forecast winds along the planned route (SimBrief navlog `wind_data`,
/// winds at ~10 levels per fix, surface to FL450) turned into one average
/// headwind per flight phase for the fuel profile.
///
/// SimBrief has no winds above FL450, so the Mach 2 cruise (FL500-600)
/// uses the FL450 wind as the nearest available. The logbook records the
/// wind the sim actually flew, so this proxy can be checked against it.
class RouteWind {
  RouteWind._();

  /// Altitudes (ft) sampled for each phase's average wind.
  static const double maxForecastFt = 45000;
  static const _accelFt = [28000.0, 34000.0, 39000.0, 45000.0];

  /// Headwind (kt, + = headwind, - = tailwind) on a leg flown on [trackDeg]
  /// at [altFt], from that fix's wind levels (interpolated as vectors;
  /// clamped to the lowest / highest level given).
  static double? headwindAt(
    List<WindLevel> levels,
    double trackDeg,
    double altFt,
  ) {
    if (levels.isEmpty) return null;
    final sorted = [...levels]..sort((a, b) => a.altFt.compareTo(b.altFt));
    // Wind FROM dir at speed -> velocity vector (east, north).
    (double, double) vec(WindLevel w) {
      final r = w.dirDeg * math.pi / 180;
      return (-w.speedKt * math.sin(r), -w.speedKt * math.cos(r));
    }

    (double, double) v;
    if (altFt <= sorted.first.altFt) {
      v = vec(sorted.first);
    } else if (altFt >= sorted.last.altFt) {
      v = vec(sorted.last);
    } else {
      var i = 1;
      while (sorted[i].altFt < altFt) {
        i++;
      }
      final a = sorted[i - 1], b = sorted[i];
      final t = (altFt - a.altFt) / math.max(b.altFt - a.altFt, 1);
      final va = vec(a), vb = vec(b);
      v = (va.$1 + (vb.$1 - va.$1) * t, va.$2 + (vb.$2 - va.$2) * t);
    }
    final tr = trackDeg * math.pi / 180;
    // Along-track component of the wind velocity is a tailwind.
    return -(v.$1 * math.sin(tr) + v.$2 * math.cos(tr));
  }

  static double _mean(Iterable<double> xs) =>
      xs.isEmpty ? 0 : xs.reduce((a, b) => a + b) / xs.length;

  static List<double> _span(double fromFt, double toFt, int n) => [
    for (var i = 0; i < n; i++) fromFt + (toFt - fromFt) * (i + 0.5) / n,
  ];

  /// Average headwind per phase of [profile] along [legs] (the navlog fixes
  /// plus the destination entry, each with its leg distance, track and
  /// winds). Each leg is assigned to the phase its midpoint falls in and
  /// averaged over the altitudes that phase is flown at. Null when the
  /// route carries no wind data.
  static PhaseWinds? phaseWinds(
    List<RoutePoint> legs,
    CruiseMissionProfile profile,
  ) {
    final usable = legs.where(
      (p) => p.legNm != null && p.trackDeg != null && p.winds.isNotEmpty,
    );
    if (usable.isEmpty) return null;

    final cruiseFt = math.min(profile.targetCruiseFl * 100.0, maxForecastFt);
    final climbTopFt = profile.supersonic
        ? ConcordeLogic.transonicStartFl * 100
        : profile.targetCruiseFl * 100.0;
    final samples = <FlightPhase, List<double>>{
      FlightPhase.climb: _span(1000, climbTopFt, 4),
      FlightPhase.accel: _accelFt,
      FlightPhase.cruise: [cruiseFt],
      FlightPhase.descent: _span(1000, cruiseFt, 5),
    };

    final climbEnd = profile.climb.distNm;
    final accelEnd = climbEnd + profile.accel.distNm;
    final total = legs.fold(0.0, (s, p) => s + (p.legNm ?? 0));
    final descentStart = total - profile.descent.distNm;
    FlightPhase phaseAt(double s) {
      if (s < climbEnd) return FlightPhase.climb;
      if (s < accelEnd) return FlightPhase.accel;
      if (s >= descentStart) return FlightPhase.descent;
      return FlightPhase.cruise;
    }

    final sum = {for (final p in FlightPhase.values) p: 0.0};
    final weight = {for (final p in FlightPhase.values) p: 0.0};
    // Nearest leg per phase, for a phase too short to hold a leg midpoint.
    final nearest = <FlightPhase, (double, RoutePoint)>{};
    var s = 0.0;
    for (final leg in legs) {
      final len = leg.legNm ?? 0;
      final mid = s + len / 2;
      s += len;
      if (leg.trackDeg == null || leg.winds.isEmpty) continue;
      double hwFor(FlightPhase ph) => _mean(
        samples[ph]!.map((a) => headwindAt(leg.winds, leg.trackDeg!, a)!),
      );
      final ph = phaseAt(mid);
      sum[ph] = sum[ph]! + hwFor(ph) * len;
      weight[ph] = weight[ph]! + len;
      for (final p in FlightPhase.values) {
        final centre = switch (p) {
          FlightPhase.climb => climbEnd / 2,
          FlightPhase.accel => (climbEnd + accelEnd) / 2,
          FlightPhase.cruise => (accelEnd + descentStart) / 2,
          FlightPhase.descent => (descentStart + total) / 2,
        };
        final d = (mid - centre).abs();
        if (nearest[p] == null || d < nearest[p]!.$1) nearest[p] = (d, leg);
      }
    }
    double phase(FlightPhase p) {
      if (weight[p]! > 0) return sum[p]! / weight[p]!;
      final leg = nearest[p]?.$2;
      if (leg == null) return 0;
      return _mean(
        samples[p]!.map((a) => headwindAt(leg.winds, leg.trackDeg!, a)!),
      );
    }

    return PhaseWinds(
      climbKt: phase(FlightPhase.climb),
      accelKt: profile.supersonic ? phase(FlightPhase.accel) : 0,
      cruiseKt: phase(FlightPhase.cruise),
      descentKt: phase(FlightPhase.descent),
    );
  }
}

enum FlightPhase { climb, accel, cruise, descent }
