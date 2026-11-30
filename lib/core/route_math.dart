import 'dart:math' as math;
import '../models/concorde_models.dart';
import 'concorde_logic.dart';

/// Distances along the planned route (what is actually flown), rather than
/// the great circle between the airports.
class RouteMath {
  RouteMath._();

  /// Straight great-circle length of the leg from [a] to [b].
  static double _gcLeg(RoutePoint a, RoutePoint b) =>
      ConcordeLogic.greatCircleNM(a.lat, a.lon, b.lat, b.lon);

  /// Length of the leg ending at [b]: its real route distance when the plan
  /// gives one ([RoutePoint.legNm]), else the great circle from [a].
  static double _leg(RoutePoint a, RoutePoint b) => b.legNm ?? _gcLeg(a, b);

  /// Total length of a polyline (nm), summed leg by leg.
  static double polylineNm(List<RoutePoint> points) {
    var total = 0.0;
    for (var i = 1; i < points.length; i++) {
      total += _leg(points[i - 1], points[i]);
    }
    return total;
  }

  /// Distance still to fly to the destination runway, keeping the
  /// procedure miles ([TerminalAllowance]) where they are flown instead of
  /// stretching the whole route uniformly:
  ///   en-route part  = remaining along the fix line, scaled so the line
  ///                    plus both allowances equals [plannedNm]
  ///   + arrival miles (STAR / approach) -- always still ahead
  ///   + departure miles, fading out over the first leg (the SID is flown
  ///     before the aircraft makes progress along the line).
  /// [remainingLineNm] / [lineNm] are along the DEP..ARR fix line (or the
  /// great circle when there are no fixes); [firstLegNm] is DEP to the
  /// first fix (the great circle has no fixes: a nominal 30 nm).
  static double remainingRouteNm({
    required double remainingLineNm,
    required double lineNm,
    required double plannedNm,
    required TerminalAllowance terminal,
    double firstLegNm = 30,
  }) {
    final rem = remainingLineNm.clamp(0.0, math.max(lineNm, 0.0));
    final enroute = plannedNm - terminal.totalNm;
    final scale = lineNm > 1 && enroute > 1 ? enroute / lineNm : 1.0;
    final flown = math.max(lineNm - rem, 0.0);
    final depLeft = (1 - flown / math.max(firstLegNm, 1.0)).clamp(0.0, 1.0);
    return rem * scale + terminal.arrNm + terminal.depNm * depLeft;
  }

  /// Distance still to fly along [points] (departure ... arrival) from the
  /// aircraft position: finds the leg the aircraft is closest to, then adds
  /// the distance to that leg's end fix and every remaining leg.
  static double remainingAlongRouteNm(
    double lat,
    double lon,
    List<RoutePoint> points,
  ) {
    if (points.isEmpty) return 0;
    if (points.length == 1) {
      return ConcordeLogic.greatCircleNM(
        lat,
        lon,
        points[0].lat,
        points[0].lon,
      );
    }

    // Suffix sums of leg lengths: after[i] = distance from points[i] to end.
    final after = List<double>.filled(points.length, 0);
    for (var i = points.length - 2; i >= 0; i--) {
      after[i] = after[i + 1] + _leg(points[i], points[i + 1]);
    }

    var bestLeg = 0;
    var bestDist = double.infinity;
    for (var i = 0; i < points.length - 1; i++) {
      final d = _distanceToSegmentNm(lat, lon, points[i], points[i + 1]);
      if (d < bestDist) {
        bestDist = d;
        bestLeg = i;
      }
    }
    final from = points[bestLeg], next = points[bestLeg + 1];
    // On a leg with a real (curved / procedure) length, stretch the
    // straight distance still to its end by the same ratio.
    final gc = _gcLeg(from, next);
    final stretch = next.legNm != null && gc > 0.5
        ? (next.legNm! / gc).clamp(1.0, 3.0)
        : 1.0;
    return ConcordeLogic.greatCircleNM(lat, lon, next.lat, next.lon) * stretch +
        after[bestLeg + 1];
  }

  /// Approximate distance from a point to a leg using a local flat
  /// projection centred on the aircraft (accurate enough to pick the leg).
  static double _distanceToSegmentNm(
    double lat,
    double lon,
    RoutePoint a,
    RoutePoint b,
  ) {
    final k = math.cos(lat * math.pi / 180);
    double dLon(double x) => ((x - lon + 540) % 360 - 180) * k * 60;
    final ax = dLon(a.lon), ay = (a.lat - lat) * 60;
    final bx = dLon(b.lon), by = (b.lat - lat) * 60;
    final vx = bx - ax, vy = by - ay;
    final len2 = vx * vx + vy * vy;
    final t = len2 == 0 ? 0.0 : ((-ax * vx - ay * vy) / len2).clamp(0.0, 1.0);
    final px = ax + t * vx, py = ay + t * vy;
    return math.sqrt(px * px + py * py);
  }
}
