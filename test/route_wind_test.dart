import 'package:concorde_efb/core/concorde_logic.dart';
import 'package:concorde_efb/core/route_wind.dart';
import 'package:concorde_efb/models/concorde_models.dart';
import 'package:concorde_efb/services/simbrief_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _levels = [
  WindLevel(0, 270, 10),
  WindLevel(24000, 270, 40),
  WindLevel(45000, 270, 80),
];

void main() {
  group('headwindAt', () {
    test('wind on the nose is a headwind, from behind a tailwind', () {
      expect(RouteWind.headwindAt(_levels, 270, 24000), closeTo(40, 0.01));
      expect(RouteWind.headwindAt(_levels, 90, 24000), closeTo(-40, 0.01));
      expect(RouteWind.headwindAt(_levels, 0, 24000), closeTo(0, 0.01));
    });

    test('interpolates between levels, clamps above the top (FL450)', () {
      expect(RouteWind.headwindAt(_levels, 270, 12000), closeTo(25, 0.01));
      expect(RouteWind.headwindAt(_levels, 270, 59000), closeTo(80, 0.01));
    });

    test('no levels -> no wind', () {
      expect(RouteWind.headwindAt(const [], 270, 30000), isNull);
    });
  });

  group('wind-aware profile (LHR-JFK, FL590)', () {
    final calm = ConcordeLogic.buildCruiseMissionProfile(3150, 590);
    final head = ConcordeLogic.buildCruiseMissionProfile(
      3150,
      590,
      winds: const PhaseWinds(
        climbKt: 60,
        accelKt: 50,
        cruiseKt: 40,
        descentKt: 50,
      ),
    );
    final tail = ConcordeLogic.buildCruiseMissionProfile(
      3150,
      590,
      winds: const PhaseWinds(
        climbKt: -60,
        accelKt: -50,
        cruiseKt: -40,
        descentKt: -50,
      ),
    );

    test('headwind costs fuel and time, tailwind saves both', () {
      expect(head.tripKg, greaterThan(calm.tripKg));
      expect(head.totalTimeH, greaterThan(calm.totalTimeH));
      expect(tail.tripKg, lessThan(calm.tripKg));
      expect(tail.totalTimeH, lessThan(calm.totalTimeH));
    });

    test('ground distance still adds up to the route', () {
      for (final p in [head, tail]) {
        expect(
          p.climb.distNm + p.accel.distNm + p.cruise.distNm + p.descent.distNm,
          closeTo(3150, 0.01),
        );
      }
    });

    test('cruise TAS stays the airspeed, not ground speed', () {
      expect(head.avgCruiseTasKt, closeTo(calm.avgCruiseTasKt, 1));
      expect(head.avgHeadwindKt, inInclusiveRange(40, 60));
      expect(calm.avgHeadwindKt, 0);
    });

    test('a 40 kt Mach 2 headwind costs a few percent, not more', () {
      final pct = (head.tripKg - calm.tripKg) / calm.tripKg * 100;
      expect(pct, inInclusiveRange(2, 8));
    });
  });

  group('phaseWinds along a route', () {
    // 1,000 nm due west in 10 legs, wind 270/40 at every level: all
    // headwind. Second half has wind 090/40: all tailwind.
    List<RoutePoint> legs(double secondHalfDir) => [
      for (var i = 0; i < 10; i++)
        RoutePoint(
          'F$i',
          0,
          -i.toDouble(),
          legNm: 100,
          trackDeg: 270,
          winds: [
            for (final a in [0.0, 24000.0, 45000.0])
              WindLevel(a, i < 5 ? 270 : secondHalfDir, 40),
          ],
        ),
    ];

    test('uniform wind gives the same component in every phase', () {
      final p = ConcordeLogic.buildCruiseMissionProfile(1000, 590);
      final w = RouteWind.phaseWinds(legs(270), p)!;
      expect(w.climbKt, closeTo(40, 0.01));
      expect(w.accelKt, closeTo(40, 0.01));
      expect(w.cruiseKt, closeTo(40, 0.01));
      expect(w.descentKt, closeTo(40, 0.01));
    });

    test('climb sees the first legs, descent the last', () {
      final p = ConcordeLogic.buildCruiseMissionProfile(1000, 590);
      final w = RouteWind.phaseWinds(legs(90), p)!;
      expect(w.climbKt, closeTo(40, 0.01));
      expect(w.descentKt, closeTo(-40, 0.01));
    });

    test('a route without winds -> null', () {
      final p = ConcordeLogic.buildCruiseMissionProfile(1000, 590);
      expect(
        RouteWind.phaseWinds([
          const RoutePoint('A', 0, 0, legNm: 500),
          const RoutePoint('B', 0, -8, legNm: 500),
        ], p),
        isNull,
      );
    });
  });

  test('SimBrief navlog winds and tracks parse (real OFP shape)', () {
    Map<String, dynamic> fix(String id, String trk) => {
      'ident': id,
      'pos_lat': '1.0',
      'pos_long': '35.0',
      'distance': '53',
      'track_true': trk,
      'wind_data': {
        'level': [
          {'altitude': '0', 'wind_dir': '227', 'wind_spd': '6', 'oat': '38'},
          {'altitude': '45000', 'wind_dir': '274', 'wind_spd': '12'},
        ],
      },
    };
    final nav = SimBriefService.navlogRoute({
      'origin': {'icao_code': 'HAAB'},
      'destination': {'icao_code': 'HKEL'},
      'navlog': {
        'fix': [fix('TIMAK', '218'), fix('HKEL', '099')],
      },
    });
    final t = nav.fixes.single;
    expect(t.trackDeg, 218);
    expect(t.winds.length, 2);
    expect(t.winds.last.altFt, 45000);
    expect(t.winds.last.dirDeg, 274);
    expect(nav.arrival!.trackDeg, 99);
    expect(nav.arrival!.winds, isNotEmpty);
  });
}
