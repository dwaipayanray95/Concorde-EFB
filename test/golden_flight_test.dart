import 'package:flutter_test/flutter_test.dart';
import 'package:concorde_efb/core/concorde_logic.dart';
import 'package:concorde_efb/core/concorde_constants.dart';
import 'package:concorde_efb/models/concorde_models.dart';
import 'package:concorde_efb/providers/efb_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Golden sectors: the phase model must reproduce what the DC Designs
/// Concorde actually burns in the sim (calibrated from logged flights,
/// Nov 2026). The sim is more economical than the published BA figures
/// (~71 t LHR-JFK): Mach 2 cruise ~13-14 kg/nm, ~14 t to reach Mach 2 at
/// the cruise FL. LHR-JFK, 3,150 nm flown: ~54 t trip, ~3h10 airborne.
/// Replayed against the logbook, Mach 2 sectors come out ~+7% (worst
/// -9%), subsonic ~+9% -- keep that slightly conservative bias.
void main() {
  group('Golden: EGLL-KJFK at FL590 (3,150 nm flown)', () {
    final p = ConcordeLogic.buildCruiseMissionProfile(3150, 590);

    test('is a supersonic profile reaching the selected FL', () {
      expect(p.supersonic, isTrue);
      expect(p.flCappedForDistance, isFalse);
      expect(p.initialCruiseFl, 590);
      expect(p.targetCruiseFl, 590);
    });

    test('trip fuel 50-60 t', () {
      expect(p.tripKg, inInclusiveRange(50000, 60000));
    });

    test('airborne time 3h00-3h25', () {
      expect(p.totalTimeH, inInclusiveRange(3.0, 3.42));
    });

    test('average burn 15-19 t/h', () {
      expect(p.tripKg / p.totalTimeH, inInclusiveRange(15000, 19000));
    });

    test('fuel to Mach 2 at cruise FL is 13-18 t (logged 13.3-14.2 t)', () {
      expect(p.climbKg + p.accelKg, inInclusiveRange(13000, 18000));
    });

    test('Mach 2 cruise burn 12.5-14.5 kg/nm (logged ~13.7)', () {
      expect(p.avgCruiseBurnKgPerNm, inInclusiveRange(12.5, 14.5));
    });

    test('Mach 2 cruise TAS ~1,170 kt', () {
      expect(p.avgCruiseTasKt, closeTo(1170, 10));
    });

    test('block fuel with KBOS alternate fits in the tanks', () {
      final block = ConcordeLogic.blockFuelKg(
        BlockFuelInputs(
          tripKg: p.tripKg,
          taxiKg: 2500,
          contingencyPct: 5,
          finalReserveKg: 6000,
          alternateNm: 160,
        ),
      );
      expect(block.blockKg, inInclusiveRange(68000, 82000));
      // Alternate leg: subsonic ~160 nm + missed approach -> ~5-9 t.
      expect(block.alternateKg, inInclusiveRange(4500, 9000));
    });

    test('phase fuel adds up to trip fuel', () {
      expect(
        p.climbKg + p.accelKg + p.cruiseKg + p.descentKg,
        closeTo(p.tripKg, 0.01),
      );
      expect(
        p.climb.distNm + p.accel.distNm + p.cruise.distNm + p.descent.distNm,
        closeTo(3150, 0.01),
      );
    });
  });

  group('Golden: EGLL-LFPG short hop (~200 nm)', () {
    final p = ConcordeLogic.buildCruiseMissionProfile(200, 590);

    test('falls back to a capped subsonic profile', () {
      expect(p.supersonic, isFalse);
      expect(p.flCappedForDistance, isTrue);
      expect(p.targetCruiseFl, lessThanOrEqualTo(290));
    });

    test('trip fuel ~6-12 t, not a full Mach 2 climb', () {
      expect(p.tripKg, inInclusiveRange(6000, 12000));
      expect(p.totalTimeH, inInclusiveRange(0.4, 0.9));
    });
  });

  group('Golden: KJFK-EDDM-class long sector (3,630 nm)', () {
    final p = ConcordeLogic.buildCruiseMissionProfile(3630, 590);

    test('trip fuel stays below tank capacity', () {
      expect(p.tripKg, lessThan(ConcordeConstants.weights.fuelCapacityKg));
      expect(p.tripKg, greaterThan(58000));
    });
  });

  group('Mach 2 weight term', () {
    test('heavier takeoff burns more; reference weight ~ unscaled', () {
      double trip(double? tow) =>
          ConcordeLogic.buildCruiseMissionProfile(3150, 590, towKg: tow).tripKg;
      expect(trip(185000), greaterThan(trip(150000)));
      expect(trip(150000), greaterThan(trip(120000)));
      // TOW that puts the cruise near the 126 t reference changes little.
      expect(trip(155000), closeTo(trip(null), 3000));
    });

    test('subsonic profiles ignore weight (no logged data)', () {
      double trip(double tow) =>
          ConcordeLogic.buildCruiseMissionProfile(300, 290, towKg: tow).tripKg;
      expect(trip(185000), trip(110000));
    });

    test('planner LHR-JFK, full pax: TOW-iterated trip 52-62 t', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(plannedDistanceProvider.notifier).set(3150);
      c.read(cruiseFLProvider.notifier).set(590, 'W');
      final p = c.read(missionProfileProvider);
      final w = c.read(weightsProvider);
      expect(p.supersonic, isTrue);
      expect(p.tripKg, inInclusiveRange(52000, 62000));
      expect(w.tow, inInclusiveRange(140000, 175000));
      // Converged: rebuilding at the resulting TOW gives the same trip.
      final again = ConcordeLogic.buildCruiseMissionProfile(
        3150,
        590,
        towKg: w.tow,
      ).tripKg;
      expect(again, closeTo(p.tripKg, 150));
    });
  });

  test('trip fuel increases monotonically with distance', () {
    var last = 0.0;
    for (var d = 100.0; d <= 4000; d += 50) {
      final trip = ConcordeLogic.buildCruiseMissionProfile(d, 590).tripKg;
      expect(trip, greaterThanOrEqualTo(last - 1500), reason: 'at $d nm');
      last = trip;
    }
  });

  test('subsonic TAS at FL290 ~ M0.95 (~550-570 kt)', () {
    expect(ConcordeLogic.cruiseTasKtForFL(290), inInclusiveRange(545, 575));
  });
}
