import '../data/flight_log.dart';

/// Rebuilds distance flown, supersonic time and (when the track records
/// it) reheat time from the 5 s track, whose timestamps are sim (zulu)
/// time. Fixes two tracker bugs: before v6.2.0 the totals were summed on
/// the wall clock (under-counted at 2x-8x sim rate); v6.2.0-v6.3.1 counted
/// sim time twice within each zulu second (over-counted, ~+18 % on a 4x
/// flight). Returns the corrected log, or null when nothing needs changing
/// (`perf.statsV2`: written by the fixed tracker or already rebuilt; or no
/// usable track).
FlightLog? recomputeStatsFromTrack(FlightLog log, DateTime nowUtc) {
  if (log.perf['statsV2'] == true) return null;
  final to = log.takeoff, td = log.touchdown;
  if (to == null || log.track.length < 2) return null;
  final tr = log.track;
  final t0 = to.millisecondsSinceEpoch ~/ 1000 - 1;
  final tdMs = (td ?? log.blockIn)?.millisecondsSinceEpoch;
  final t1 = tdMs == null ? null : tdMs ~/ 1000;
  // The sim clock can jump back (time sync) mid-flight, so the flight
  // window is cut by track order: from the first point at takeoff to the
  // point the tracker added at touchdown (the last one at that time).
  final from = tr.indexWhere((p) => p[0] >= t0);
  var last = t1 == null ? tr.length - 1 : tr.lastIndexWhere((p) => p[0] == t1);
  if (last < 0) last = tr.lastIndexWhere((p) => p[0] <= t1! + 1);
  if (from < 0 || last <= from) return null;

  var nm = 0.0, ssSec = 0.0, rhSec = 0.0;
  final hasMach = tr.first.length > 7;
  final hasReheat = tr.first.length > 13;
  for (var i = from + 1; i <= last; i++) {
    final a = tr[i - 1], b = tr[i];
    final dt = (b[0] - a[0]).toDouble();
    // Skip sim-clock jumps (time sync, slew, pause): the 5 s wall sample
    // is at most ~40 s of sim time even at 8x.
    if (dt <= 0 || dt > 60) continue;
    nm += (a[4] + b[4]) / 2 * dt / 3600;
    if (hasMach && a[7] >= 1 && b[7] >= 1) ssSec += dt;
  }
  // Reheat is lit on the takeoff roll too: count it over the whole track.
  if (hasReheat) {
    for (var i = 1; i < tr.length; i++) {
      final dt = (tr[i][0] - tr[i - 1][0]).toDouble();
      if (dt > 0 && dt <= 60 && tr[i - 1][13] > 0 && tr[i][13] > 0) {
        rhSec += dt;
      }
    }
  }
  if (nm <= 0) return null;

  return FlightLog.fromJson({
    ...log.toJson(),
    'updatedAt': nowUtc.toIso8601String(),
    'distanceNm': nm,
    'supersonicSec': hasMach ? ssSec : log.supersonicSec,
    'reheatSec': hasReheat ? rhSec : log.reheatSec,
    'perf': {...log.perf, 'simTimeStats': true, 'statsV2': true},
  });
}

/// Track column of the sim's total weight (bridge `grossWeightKg`, -1 when
/// absent) and of fuel on board.
const _gwCol = 14, _fuelCol = 8;

/// Before v6.3.2 each tank's real reading was capped at an approximate
/// tank size, so with a full trim tank the fuel on board was under-read
/// (~6 t at block-out) until that tank drained below the cap. Total weight
/// minus fuel is constant in flight (fuel is the only thing burned off),
/// so where the track records total weight, fuel is rebuilt as total
/// weight minus that constant, taken at the end of the flight (tanks low,
/// nothing capped). Returns the corrected log, or null when the track has
/// no total weight or its fuel already agrees with it.
FlightLog? recomputeFuelFromWeight(FlightLog log, DateTime nowUtc) {
  final pts = [
    for (final p in log.track)
      if (p.length > _gwCol && p[_gwCol] > 0) p,
  ];
  if (pts.length < 2) return null;
  final ref = pts.last[_gwCol] - pts.last[_fuelCol];
  final off = pts.map((p) => (p[_gwCol] - p[_fuelCol] - ref).abs());
  if (off.reduce((a, b) => a > b ? a : b) <= 300) return null;

  double fix(num gw) => (gw - ref).toDouble();
  final track = [
    for (final p in log.track)
      if (p.length > _gwCol && p[_gwCol] > 0)
        ([...p]..[_fuelCol] = fix(p[_gwCol]).round())
      else
        p,
  ];
  // Milestone figures: the tracker adds a track point at each milestone
  // (first point at block-out); correct by that point's offset.
  double? at(DateTime? when, double? kg) {
    if (when == null || kg == null) return kg;
    final s = when.millisecondsSinceEpoch ~/ 1000;
    final p = pts.where((p) => p[0] == s).firstOrNull;
    return p == null ? kg : fix(p[_gwCol]);
  }

  final first = log.track.first;
  final blockOut = first.length > _gwCol && first[_gwCol] > 0
      ? fix(first[_gwCol])
      : log.fuelBlockOutKg;
  return FlightLog.fromJson({
    ...log.toJson(),
    'updatedAt': nowUtc.toIso8601String(),
    'fuelBlockOutKg': blockOut,
    'fuelTakeoffKg': at(log.takeoff, log.fuelTakeoffKg),
    'fuelLandingKg': at(log.touchdown, log.fuelLandingKg),
    'fuelBlockInKg': at(log.blockIn, log.fuelBlockInKg),
    'track': track,
    'perf': {...log.perf, 'fuelFromWeight': true},
  });
}
