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

  test('runs once and skips logs from the fixed tracker', () {
    final fixed = recomputeStatsFromTrack(_oldLog(), now)!;
    expect(fixed.perf['statsV2'], isTrue);
    expect(recomputeStatsFromTrack(fixed, now), isNull);
    expect(
      recomputeStatsFromTrack(_oldLog(perf: {'statsV2': true}), now),
      isNull,
    );
  });

  test('lowers figures the v6.2 tracker over-counted', () {
    final over = FlightLog.fromJson({
      ..._oldLog(perf: {'simTimeStats': true}).toJson(),
      'distanceNm': 1380.0,
      'supersonicSec': 4250.0,
    });
    final fixed = recomputeStatsFromTrack(over, now)!;
    expect(fixed.distanceNm, closeTo(1170, 1));
    expect(fixed.supersonicSec, closeTo(3600, 1));
  });

  test('skips sim-clock jumps', () {
    final log = _oldLog();
    final track = [...log.track];
    // Clock jumps back 15 min, then runs on from there.
    for (var i = 90; i < track.length; i++) {
      track[i] = [...track[i]]..[0] = track[i][0] - 900;
    }
    final last = track.length - 1;
    final jumped = FlightLog.fromJson({
      ...log.toJson(),
      'track': track,
      'touchdown': DateTime.fromMillisecondsSinceEpoch(
        (track[last][0] * 1000).toInt(),
        isUtc: true,
      ).toIso8601String(),
    });
    final fixed = recomputeStatsFromTrack(jumped, now)!;
    // One 20 s step lost to the jump, the rest counted once.
    expect(fixed.distanceNm, closeTo(1170 - 1170 * 20 / 3600, 1));
  });

  group('fuel from total weight', () {
    // Cols 0-13 as the tracker writes them, 14 = total weight. The tanks
    // read 6 t low until point 60 (a capped tank), then correct.
    FlightLog log({bool capped = true}) {
      final s0 = _to.millisecondsSinceEpoch ~/ 1000;
      const zfw = 92000;
      return FlightLog(
        id: 'AIC1X-20261130T1615Z',
        updatedAt: _to,
        blockOut: DateTime.fromMillisecondsSinceEpoch(s0 * 1000, isUtc: true),
        takeoff: DateTime.fromMillisecondsSinceEpoch(
          (s0 + 100) * 1000,
          isUtc: true,
        ),
        fuelBlockOutKg: capped ? 68000 : 74000,
        fuelTakeoffKg: capped ? 67000 : 73000,
        track: [
          for (var i = 0; i <= 120; i++)
            () {
              final fuel = 74000 - i * 100;
              final read = capped && i < 60 ? fuel - 6000 : fuel;
              return <num>[
                s0 + i * 20, 0, 0, 0, 0, 0, 0, 0, read, 0, 0, 0, 0, 0, //
                zfw + fuel,
              ];
            }(),
        ],
      );
    }

    test('rebuilds fuel on board where the tanks under-read', () {
      final fixed = recomputeFuelFromWeight(log(), now)!;
      expect(fixed.fuelBlockOutKg, 74000);
      expect(fixed.fuelTakeoffKg, 73500); // point 5 = takeoff
      expect(fixed.track[10][8], 73000);
      expect(fixed.track[100][8], 64000);
      expect(fixed.perf['fuelFromWeight'], isTrue);
      expect(recomputeFuelFromWeight(fixed, now), isNull);
    });

    test('leaves logs alone when the tanks agree or there is no weight', () {
      expect(recomputeFuelFromWeight(log(capped: false), now), isNull);
      expect(recomputeFuelFromWeight(_oldLog(), now), isNull);
    });
  });
}
