import 'dart:math' as math;

import '../data/flight_log.dart';

/// Logs written before v6.2.0 summed distance flown and supersonic time
/// over wall-clock steps, so flights at 2x-8x sim rate were heavily
/// under-counted. Track timestamps were always sim (zulu) time, so both
/// can be rebuilt from the track. Returns the corrected log, or null when
/// nothing needs changing (already on sim time -- every log from v6.2.0
/// on carries `perf.simTimeStats` -- or no usable track).
///
/// Reheat time can't be rebuilt (older tracks don't record reheat) and is
/// left as logged.
FlightLog? recomputeStatsFromTrack(FlightLog log, DateTime nowUtc) {
  if (log.perf['simTimeStats'] == true) return null;
  final to = log.takeoff, td = log.touchdown;
  if (to == null || log.track.length < 2) return null;
  final t0 = to.millisecondsSinceEpoch ~/ 1000 - 1;
  final t1 = (td ?? log.blockIn)?.millisecondsSinceEpoch;
  final end = t1 == null ? null : t1 ~/ 1000 + 1;

  var nm = 0.0, ssSec = 0.0;
  final hasMach = log.track.first.length > 7;
  for (var i = 1; i < log.track.length; i++) {
    final a = log.track[i - 1], b = log.track[i];
    if (a[0] < t0 || (end != null && b[0] > end)) continue;
    final dt = (b[0] - a[0]).toDouble();
    // Skip sim-clock jumps (time sync, slew, pause): the 5 s wall sample
    // is at most ~40 s of sim time even at 8x.
    if (dt <= 0 || dt > 60) continue;
    nm += (a[4] + b[4]) / 2 * dt / 3600;
    if (hasMach && a[7] >= 1 && b[7] >= 1) ssSec += dt;
  }

  // The bug only ever under-counted, so never lower a stored figure.
  final perf = {...log.perf, 'simTimeStats': true};
  return FlightLog.fromJson({
    ...log.toJson(),
    'updatedAt': nowUtc.toIso8601String(),
    'distanceNm': math.max(log.distanceNm, nm),
    'supersonicSec': hasMach
        ? math.max(log.supersonicSec, ssSec)
        : log.supersonicSec,
    'perf': perf,
  });
}
