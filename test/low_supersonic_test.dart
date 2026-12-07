import 'package:concorde_efb/core/concorde_logic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('speed limit by level', () {
    test('VMO converted to Mach, capped at MMO 2.04', () {
      expect(ConcordeLogic.maxMachAtFl(300), closeTo(1.02, 0.02));
      expect(ConcordeLogic.maxMachAtFl(370), closeTo(1.32, 0.02));
      expect(ConcordeLogic.maxMachAtFl(400), closeTo(1.50, 0.02));
      expect(ConcordeLogic.maxMachAtFl(510), closeTo(2.04, 0.01));
      expect(ConcordeLogic.maxMachAtFl(600), 2.04);
    });
  });

  group('short sector flown low supersonic', () {
    test('cruises at the speed limit for its level, ~38 kg/nm', () {
      final p = ConcordeLogic.buildCruiseMissionProfile(
        450,
        380,
        lowSupersonic: true,
      );
      expect(p.supersonic, isFalse);
      expect(p.lowSupersonic, isTrue);
      expect(p.cruiseMach, closeTo(1.38, 0.02));
      expect(p.avgCruiseBurnKgPerNm, closeTo(38, 2));
      // Faster but thirstier than M0.95.
      final sub = ConcordeLogic.buildCruiseMissionProfile(450, 380);
      expect(p.totalTimeH, lessThan(sub.totalTimeH));
      expect(p.tripKg, greaterThan(sub.tripKg));
      expect(sub.cruiseMach, 0.95);
    });

    test(
      'stays M0.95 where the limit is under M1.2, and on Mach 2 sectors',
      () {
        expect(
          ConcordeLogic.buildCruiseMissionProfile(
            250,
            290,
            lowSupersonic: true,
          ).lowSupersonic,
          isFalse,
        );
        final m2 = ConcordeLogic.buildCruiseMissionProfile(
          3000,
          590,
          lowSupersonic: true,
        );
        expect(m2.supersonic, isTrue);
        expect(m2.lowSupersonic, isFalse);
        expect(m2.cruiseMach, closeTo(2.04, 0.001));
      },
    );

    test('the planner picks the highest level that fits below FL410', () {
      expect(
        ConcordeLogic.plannedCruiseFl(500, direction: 'W', lowSupersonic: true),
        greaterThan(ConcordeLogic.plannedCruiseFl(500, direction: 'W')),
      );
      expect(
        ConcordeLogic.plannedCruiseFl(500, direction: 'W', lowSupersonic: true),
        lessThan(ConcordeLogic.supersonicMinFl),
      );
    });
  });

  group('climb and descent by altitude (logged tables)', () {
    test('higher levels take longer to climb to and descend from', () {
      final c24 = ConcordeLogic.estimateClimb(24000);
      final c38 = ConcordeLogic.estimateClimb(38000);
      expect(c24.timeH * 60, closeTo(7.4, 0.1));
      expect(c38.timeH * 60, closeTo(15.25, 0.1));
      expect(c38.distNm, greaterThan(c24.distNm));
      final d38 = ConcordeLogic.estimateDescent(38000);
      final d59 = ConcordeLogic.estimateDescent(59000);
      expect(d38.timeH * 60, closeTo(24.9, 0.1));
      expect(d59.distNm, closeTo(241, 1));
      expect(d59.timeH, greaterThan(d38.timeH));
    });

    test('a headwind shortens the ground covered in the climb', () {
      final calm = ConcordeLogic.estimateClimb(24000);
      final head = ConcordeLogic.estimateClimb(24000, headwindKt: 40);
      expect(head.timeH, calm.timeH);
      expect(head.distNm, closeTo(calm.distNm - 40 * calm.timeH, 0.01));
    });
  });
}
