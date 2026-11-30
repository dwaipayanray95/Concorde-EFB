import 'package:concorde_efb/core/concorde_logic.dart';
import 'package:concorde_efb/core/route_math.dart';
import 'package:concorde_efb/models/concorde_models.dart';
import 'package:concorde_efb/services/simbrief_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Navlog of a real SimBrief OFP (HAAB 07R SHAL2A ... KIME2Z HKEL 08,
/// route_distance 596): ident, lat, lon, leg distance.
const _navlog = [
  ['AB801', '8.898908', '38.842522', '12'],
  ['AB804', '8.645050', '38.756419', '16'],
  ['TOC', '8.092127', '38.569784', '35'],
  ['SHALA', '7.481111', '38.364167', '39'],
  ['OKNET', '6.530833', '38.106389', '59'],
  ['RUDOL', '3.996667', '37.418333', '158'],
  ['KAMAS', '1.620714', '35.850989', '171'],
  ['TOD', '1.245070', '35.603690', '27'],
  ['KIMET', '1.130589', '35.528342', '8'],
  ['TIMAK', '0.448686', '34.979869', '53'],
  ['HKEL', '0.404011', '35.236714', '18'],
];

Map<String, dynamic> _ofp() => {
  'origin': {'icao_code': 'HAAB'},
  'destination': {'icao_code': 'HKEL'},
  'navlog': {
    'fix': [
      for (final f in _navlog)
        {'ident': f[0], 'pos_lat': f[1], 'pos_long': f[2], 'distance': f[3]},
    ],
  },
};

void main() {
  group('SimBrief navlog leg distances', () {
    final nav = SimBriefService.navlogRoute(_ofp());
    final line = [
      const RoutePoint('HAAB', 8.975042, 38.7994),
      ...nav.fixes,
      RoutePoint('HKEL', 0.404011, 35.236714, legNm: nav.arrival?.legNm),
    ];

    test('legs add up to SimBrief route_distance, final leg kept', () {
      expect(nav.fixes.length, 10);
      expect(nav.arrival?.legNm, 18);
      expect(RouteMath.polylineNm(line), closeTo(596, 0.01));
      // The straight line is shorter: procedures are in the leg distances.
      final straight = RouteMath.polylineNm([
        for (final p in line) RoutePoint(p.ident, p.lat, p.lon),
      ]);
      expect(straight, lessThan(590));
    });

    test('remaining distance follows the real legs to the runway', () {
      double rem(double lat, double lon) =>
          RouteMath.remainingAlongRouteNm(lat, lon, line);
      expect(rem(8.975042, 38.7994), closeTo(596, 3)); // at the gate
      expect(rem(0.448686, 34.979869), closeTo(18, 0.5)); // at TIMAK
      expect(rem(1.245070, 35.603690), closeTo(79, 1)); // TOD: 8+53+18
    });

    test('a fix without a position carries its leg to the next one', () {
      final ofp = _ofp();
      final fixes = (ofp['navlog'] as Map)['fix'] as List;
      (fixes[1] as Map)['pos_lat'] = ''; // AB804 unusable
      final n = SimBriefService.navlogRoute(ofp);
      expect(n.fixes.map((f) => f.ident), isNot(contains('AB804')));
      expect(n.fixes[1].ident, 'TOC');
      expect(n.fixes[1].legNm, 16 + 35);
    });
  });

  group('remainingRouteNm (no leg distances: files / manual)', () {
    const t = TerminalAllowance(depNm: 20, arrNm: 40);
    double rem(double remLine) => RouteMath.remainingRouteNm(
      remainingLineNm: remLine,
      lineNm: 3000,
      plannedNm: 3060,
      terminal: t,
      firstLegNm: 30,
    );

    test('at the gate it is the whole planned distance', () {
      expect(rem(3000), closeTo(3060, 0.01));
    });

    test('departure miles fade over the first leg', () {
      expect(rem(2985), closeTo(2985 + 40 + 10, 0.01));
      expect(rem(2900), closeTo(2900 + 40, 0.01));
    });

    test('arrival miles stay ahead to the runway (TOD not too late)', () {
      expect(rem(200), closeTo(240, 0.01));
      expect(rem(0), closeTo(40, 0.01));
    });

    test('with real legs (no allowance) it is just the line', () {
      expect(
        RouteMath.remainingRouteNm(
          remainingLineNm: 300,
          lineNm: 596,
          plannedNm: 596,
          terminal: TerminalAllowance.none,
        ),
        closeTo(300, 0.01),
      );
    });
  });

  test('typical allowances match the great-circle estimate terminal miles', () {
    expect(
      const TerminalAllowance().totalNm,
      ConcordeLogic.terminalProceduresNm,
    );
  });
}
