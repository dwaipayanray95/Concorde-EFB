import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/concorde_models.dart';

class SimBriefService {
  static const String baseUrl =
      'https://www.simbrief.com/api/xml.fetcher.php?username={USERNAME}&json=1';

  Future<Map<String, dynamic>?> fetchLatestOFP(String username) async {
    try {
      final url = baseUrl.replaceAll(
        '{USERNAME}',
        Uri.encodeComponent(username),
      );
      final response = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return json.decode(response.body);
      }
    } catch (_) {
      // Fall through to null: caller surfaces the failure to the user.
    }
    return null;
  }

  /// Route fixes with coordinates from the OFP navlog, excluding the
  /// departure/arrival airports themselves. SimBrief returns `fix` as a
  /// list, or a single object for a one-fix route.
  /// Navlog fixes (airports excluded) with each leg's real distance along
  /// the route (`distance`: SID / STAR geometry included; the legs add up
  /// to `route_distance`), its true track and the forecast winds at that
  /// fix by level (`wind_data`, surface to FL450). TOC / TOD pseudo-fixes
  /// are kept so the legs stay contiguous. [arrival] is the destination's
  /// own entry: the final leg to the runway.
  static ({List<RoutePoint> fixes, RoutePoint? arrival}) navlogRoute(
    Map<String, dynamic> ofp,
  ) {
    List asList(Object? raw) =>
        raw is List ? raw : (raw is Map ? [raw] : const []);
    double? num(Object? v) => double.tryParse('${v ?? ''}');
    List<WindLevel> winds(Map f) {
      final w = f['wind_data'];
      final levels = asList(w is Map ? w['level'] : null);
      return [
        for (final l in levels)
          if (l is Map &&
              num(l['altitude']) != null &&
              num(l['wind_dir']) != null &&
              num(l['wind_spd']) != null)
            WindLevel(
              num(l['altitude'])!,
              num(l['wind_dir'])!,
              num(l['wind_spd'])!,
            ),
      ];
    }

    final list = asList(ofp['navlog']?['fix']);
    final origin = '${ofp['origin']?['icao_code'] ?? ''}'.toUpperCase();
    final dest = '${ofp['destination']?['icao_code'] ?? ''}'.toUpperCase();
    final fixes = <RoutePoint>[];
    RoutePoint? arrival;
    double? pending; // leg of a dropped (no-position) fix, carried forward
    for (final f in list) {
      if (f is! Map) continue;
      final ident = '${f['ident'] ?? ''}'.toUpperCase();
      final leg = num(f['distance']);
      if (ident == origin) continue;
      final lat = num(f['pos_lat']);
      final lon = num(f['pos_long']);
      final legNm = leg == null ? null : leg + (pending ?? 0);
      if (ident == dest && fixes.isNotEmpty) {
        arrival = RoutePoint(
          ident,
          lat ?? 0,
          lon ?? 0,
          legNm: legNm,
          trackDeg: num(f['track_true']),
          winds: winds(f),
        );
        break;
      }
      if (lat == null || lon == null) {
        if (leg != null) pending = (pending ?? 0) + leg;
        continue;
      }
      fixes.add(
        RoutePoint(
          ident,
          lat,
          lon,
          legNm: legNm,
          trackDeg: num(f['track_true']),
          winds: winds(f),
        ),
      );
      pending = null;
    }
    return (fixes: fixes, arrival: arrival);
  }

  static List<RoutePoint> navlogFixes(Map<String, dynamic> ofp) =>
      navlogRoute(ofp).fixes;

}
