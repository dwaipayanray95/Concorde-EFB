import 'package:concorde_efb/features/logbook/data/flight_log.dart';
import 'package:concorde_efb/features/logbook/domain/log_migrations.dart';
import 'package:flutter_test/flutter_test.dart';

final _to = DateTime.utc(2026, 11, 20, 15, 40);

/// An old-style log flown at 4x sim rate: track points 20 s of sim time
/// apart, but distance / supersonic time summed on the wall clock (1/4).
FlightLog _oldLog({Map<String, dynamic> perf = const {}}) {
  final s0 = _to.millisecondsSinceEpoch ~/ 1000;
  final track = <List<num>>[
    for (var i = 0; i <= 180; i++)
      // epoch, lat, lon, alt, gs, ias, vs, mach, fuel, cg
      [s0 + i * 20, 0, 0, 58000, 1170, 450, 0, 2.02, 40000 - i * 90, 58],
  ];
  return FlightLog(
    id: 'AIC1X-20261120T1533Z',
    updatedAt: _to,
    blockOut: _to.subtract(const Duration(minutes: 10)),
    takeoff: _to,
    touchdown: _to.add(const Duration(hours: 1)),
    distanceNm: 1170 / 4,
    supersonicSec: 900,
    reheatSec: 120,
    track: track,
    perf: perf,
  );
}

void main() {
  final now = DateTime.utc(2026, 11, 30, 12);

  test('rebuilds distance and supersonic time on sim time', () {
    final fixed = recomputeStatsFromTrack(_oldLog(), now)!;
    expect(fixed.distanceNm, closeTo(1170, 1));
    expect(fixed.supersonicSec, closeTo(3600, 1));
    expect(fixed.reheatSec, 120); // no reheat column in old tracks
    expect(fixed.perf['simTimeStats'], isTrue);
    expect(fixed.updatedAt, now); // so phones pick up the fix
  });

  test('runs once and skips new logs', () {
    final fixed = recomputeStatsFromTrack(_oldLog(), now)!;
    expect(recomputeStatsFromTrack(fixed, now), isNull);
    expect(
      recomputeStatsFromTrack(_oldLog(perf: {'simTimeStats': true}), now),
      isNull,
    );
  });

  test('skips sim-clock jumps and never lowers a stored figure', () {
    final log = _oldLog();
    final track = [...log.track];
    // Clock jumps back 15 min, then forward again.
    track[90] = [...track[90]]..[0] = track[90][0] - 900;
    final jumped = FlightLog.fromJson({
      ...log.toJson(),
      'track': track,
      'distanceNm': 5000.0,
    });
    final fixed = recomputeStatsFromTrack(jumped, now)!;
    expect(fixed.distanceNm, 5000);
    expect(fixed.supersonicSec, lessThan(3600));
  });
}
