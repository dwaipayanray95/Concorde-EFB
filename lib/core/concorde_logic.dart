import 'dart:math' as math;
import '../models/concorde_models.dart';
import 'concorde_constants.dart';
import 'metar_parser.dart';

class ConcordeLogic {
  static double toRad(double deg) => (deg * math.pi) / 180;
  static double nmFromKm(double km) => km * 0.539957;

  static double greatCircleNM(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const rKm = 6371.0088;
    final phi1 = toRad(lat1);
    final phi2 = toRad(lat2);
    final dphi = toRad(lat2 - lat1);
    final dlambda = toRad(lon2 - lon1);
    final a =
        math.sin(dphi / 2) * math.sin(dphi / 2) +
        math.cos(phi1) *
            math.cos(phi2) *
            math.sin(dlambda / 2) *
            math.sin(dlambda / 2);
    return nmFromKm(2 * rKm * math.asin(math.sqrt(a)));
  }

  static double initialBearingDeg(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    final phi1 = toRad(lat1);
    final phi2 = toRad(lat2);
    final dlambda = toRad(lon2 - lon1);
    final y = math.sin(dlambda) * math.cos(phi2);
    final x =
        math.cos(phi1) * math.sin(phi2) -
        math.sin(phi1) * math.cos(phi2) * math.cos(dlambda);
    final theta = math.atan2(y, x);
    final deg = (theta * 180) / math.pi;
    return deg >= 0 ? deg % 360 : (deg % 360) + 360;
  }

  static String inferDirectionEW(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    final brg = initialBearingDeg(lat1, lon1, lat2, lon2);
    return brg < 180 ? 'E' : 'W';
  }

  static List<int> nonRvsmValidFLs(String direction) {
    final start = direction == 'E' ? 410 : 430;
    final levels = <int>[];
    for (int fl = start; fl <= 590; fl += 40) {
      levels.add(fl);
    }
    return levels;
  }

  static double snapToNonRvsm(double fl, String? direction) {
    if (fl < 410) return fl;

    List<int> validLevels;
    if (direction != null) {
      validLevels = nonRvsmValidFLs(direction);
    } else {
      validLevels = [...nonRvsmValidFLs('E'), ...nonRvsmValidFLs('W')];
      validLevels.sort();
    }

    int best = validLevels[0];
    double bestDiff = (best - fl).abs();

    for (final v in validLevels) {
      final d = (v - fl).abs();
      if (d < bestDiff || (d == bestDiff && v < best)) {
        best = v;
        bestDiff = d;
      }
    }

    return best.toDouble();
  }

  static double clampCruiseFL(double input) {
    return input.clamp(0, 590).toDouble();
  }

  // ---------------------------------------------------------------------
  // Atmosphere / speed helpers
  // ---------------------------------------------------------------------

  /// ISA speed of sound (kt) at a flight level. Temperature lapses at
  /// 1.98 C/1000 ft to the tropopause (36,089 ft), constant -56.5 C above.
  static double speedOfSoundKtAtFL(double fl) {
    final altFt = math.max(fl, 0.0) * 100;
    final tempK = altFt >= 36089 ? 216.65 : 288.15 - 0.0019812 * altFt;
    return 661.47 * math.sqrt(tempK / 288.15);
  }

  /// Cruise TAS for a flight level. Supersonic levels (FL410+) are flown at
  /// the cruise Mach, which in the isothermal stratosphere is the same TAS
  /// at every level (~1,170 kt at M2.04). Below FL410 Concorde cruises
  /// subsonic at M0.95 (FL250+), slower lower down.
  static double cruiseTasKtForFL(double fl) {
    final clamped = clampCruiseFL(fl);
    if (clamped >= supersonicMinFl) {
      return ConcordeConstants.speeds.cruiseMach * speedOfSoundKtAtFL(clamped);
    }
    final mach = clamped >= 250
        ? subsonicCruiseMach
        : math.max(0.55, subsonicCruiseMach * clamped / 250);
    return mach * speedOfSoundKtAtFL(clamped);
  }

  /// Steady cruise fuel flow (4 engines, kg/h) at a given FL. Supersonic:
  /// ~21 t/h at FL500 (start of cruise, heavy) tapering to ~17.5 t/h at
  /// FL600 (end of cruise-climb, light), and higher if held lower than
  /// FL500. Subsonic (below FL410): flat M0.95 figure.
  static double cruiseFuelFlowKgHAtFL(double fl) {
    final f = ConcordeConstants.fuel;
    if (fl < supersonicMinFl) return f.subsonicCruiseFuelFlowKgH;
    final hi = f.supersonicCruiseFuelFlowKgHAtFl500;
    final lo = f.supersonicCruiseFuelFlowKgHAtFl600;
    final perFl = (hi - lo) / 100;
    final clamped = fl.clamp(supersonicMinFl, 600).toDouble();
    return hi - perFl * (clamped - 500);
  }

  static double cruiseTimeHours(double distanceNM, {double? tasKT}) {
    final speed = tasKT ?? ConcordeConstants.speeds.cruiseTasKt;
    if (speed <= 0) throw Exception("TAS must be positive");
    return distanceNM / speed;
  }

  // ---------------------------------------------------------------------
  // Mission profile
  // ---------------------------------------------------------------------

  static const double supersonicMinFl = 410;
  static const double subsonicCruiseMach = 0.95;

  /// VMO (kt CAS) by flight level: Concorde's published VMO/MMO envelope
  /// (BA Flying Manual; the DC Designs manual only gives MMO 2.04 and the
  /// 127 C nose limit): 400 kt to FL320, rising linearly to 530 kt at
  /// FL430, 530 kt above -- where it meets MMO 2.04 at about FL510.
  static double vmoKcasAtFl(double fl) {
    if (fl <= 320) return 400;
    if (fl <= 430) return 400 + 130 * (fl - 320) / 110;
    return 530;
  }

  /// ISA static pressure ratio p / p0 at [altFt].
  static double pressureRatioAtFt(double altFt) => altFt < 36089
      ? math.pow(1 - 6.87559e-6 * altFt, 5.2559).toDouble()
      : 0.22336 * math.exp(-4.80634e-5 * (altFt - 36089));

  /// Highest Mach allowed at [fl]: the VMO CAS converted to Mach at that
  /// level (subsonic / Rayleigh pitot relations), capped at MMO.
  static double maxMachAtFl(double fl) {
    final cas = vmoKcasAtFl(fl);
    final qcOverP0 = math.pow(1 + 0.2 * math.pow(cas / 661.4788, 2), 3.5) - 1;
    final r = qcOverP0 / pressureRatioAtFt(fl * 100);
    var m = math.sqrt(5 * (math.pow(r + 1, 2 / 7) - 1));
    if (m > 1) {
      // Rayleigh supersonic pitot formula, solved by Newton iteration.
      for (var i = 0; i < 30; i++) {
        final k = 166.92158 * math.pow(m, 7) / math.pow(7 * m * m - 1, 2.5);
        final f = k - 1 - r;
        final d = k * (7 / m - 35 * m / (7 * m * m - 1));
        m -= f / d;
      }
    }
    return math.min(m, ConcordeConstants.speeds.mmo);
  }

  /// Low supersonic cruise for sectors too short for Mach 2 (owner
  /// setting, on by default): at the planned level below FL410, as fast as
  /// the speed limit allows there ([maxMachAtFl]), when that is at least
  /// [lowSupersonicMinMach] (about FL345 up).
  static const double lowSupersonicMinMach = 1.2;

  /// Burn ~ dynamic pressure (p x M^2) at constant drag coefficient:
  /// flow = k x (p / p0) x M^2. Fitted to two logged sectors (Dec 2026:
  /// EFHK-EFKT M1.29 at 36,900 ft, 27.1 t/h; VCBI-VOBL M1.23 at 38,500 ft,
  /// 23.9 t/h; top of climb to top of descent, reheat acceleration
  /// included). Along the VMO line this is ~38 kg/nm at every level.
  /// Supersonic drag coefficient actually falls with Mach, so higher
  /// Machs plan on the safe side.
  static const double lowSupersonicFlowK = 77700;

  static double lowSupersonicFlowKgH(double fl, double mach) =>
      lowSupersonicFlowK * pressureRatioAtFt(fl * 100) * mach * mach;

  /// Subsonic level used when a supersonic FL was selected but the sector
  /// is too short to go supersonic.
  static const double subsonicFallbackFl = 290;

  /// Level where the reheat goes on for the transonic acceleration:
  /// FL240 at M0.95 (DC Designs manual tutorial), reheat off at M1.7.
  static const double transonicStartFl = 240;

  static const double cruiseClimbStepFl = 20;

  /// Transonic acceleration M0.95 (~FL285) -> Mach 2 level at the cruise
  /// FL: ~16 min, ~245 nm (logged DC Designs flights). Mach 2 cruise then
  /// starts at the selected FL -- the sim reaches FL570-600 within this
  /// phase instead of cruise-climbing up from FL500.
  static const double transonicAccelNm = 245;
  static const double transonicAccelTimeH = 16 / 60;

  /// Shortest supersonic cruise worth planning after climb + accel and
  /// before the deceleration.
  static const double minSupersonicCruiseNm = 100;
  static const double minSubsonicCruiseNm = 20;

  /// Climb from lift-off to an altitude above the field: (1,000 ft, min,
  /// nm). Medians of 25 logged DC Designs flights (Dec 2026; above FL240
  /// subsonic / low supersonic climbs only -- Mach 2 sectors switch to the
  /// transonic acceleration there). Departure procedures and the 250 kt
  /// segment are inside the figures.
  static const List<(double, double, double)> climbTable = [
    (0, 0, 0),
    (5, 1.7, 7),
    (10, 3.3, 15),
    (15, 4.9, 26),
    (20, 6.3, 38),
    (24, 7.4, 45),
    (28, 8.6, 56),
    (32, 10.3, 72),
    (36, 13.5, 100),
    (40, 17.0, 140),
  ];

  /// Descent from an altitude above the field to touchdown, deceleration
  /// and approach included: (1,000 ft, min, nm). Medians of the same logged
  /// flights; descents from FL200-300 are fast (4,000-8,000 fpm at idle),
  /// the last 10,000 ft and the approach take most of the time.
  static const List<(double, double, double)> descentTable = [
    (0, 0, 0),
    (5, 8.7, 34),
    (10, 15.5, 61),
    (15, 18.5, 87),
    (20, 20.1, 109),
    (24, 20.2, 114),
    (28, 20.9, 119),
    (32, 21.7, 132),
    (36, 23.2, 143),
    (40, 26.6, 163),
    (45, 31.2, 181),
    (50, 32.9, 205),
    (55, 33.8, 226),
    (60, 35.0, 245),
  ];

  /// (minutes, nm) at [altFt] in [table], linear between rows and
  /// extrapolated from the last two rows above the top.
  static (double, double) _lookup(
    List<(double, double, double)> table,
    double altFt,
  ) {
    final k = math.max(altFt, 0.0) / 1000;
    var i = 1;
    while (i < table.length - 1 && table[i].$1 < k) {
      i++;
    }
    final a = table[i - 1], b = table[i];
    final t = (k - a.$1) / (b.$1 - a.$1);
    return (a.$2 + (b.$2 - a.$2) * t, a.$3 + (b.$3 - a.$3) * t);
  }

  /// Takeoff + climb to [toAltFt] above the field, from [climbTable]. The
  /// climb takes a fixed time, so a headwind shortens the ground covered.
  static ProfileSegment estimateClimb(double toAltFt, {double headwindKt = 0}) {
    final (min, nm) = _lookup(climbTable, toAltFt);
    final tH = min / 60;
    return ProfileSegment(
      timeH: tH,
      distNm: math.max(nm - headwindKt * tH, nm * 0.3),
    );
  }

  /// Deceleration + descent + approach from [fromAltFt] above the field,
  /// from [descentTable] (still air: wind is applied by the caller).
  static ProfileSegment estimateDescent(double fromAltFt) {
    final (min, nm) = _lookup(descentTable, fromAltFt);
    return ProfileSegment(timeH: min / 60, distNm: nm);
  }

  /// Highest subsonic FL whose climb + descent (+ a short cruise) fit in
  /// [distanceNM] -- so a 150 nm hop isn't planned with a climb to FL290.
  static double maxSubsonicFlForDistance(double distanceNM) {
    for (var fl = 400.0; fl > 50; fl -= 10) {
      final need =
          estimateClimb(fl * 100).distNm +
          estimateDescent(fl * 100).distNm +
          minSubsonicCruiseNm;
      if (need <= distanceNM) return fl;
    }
    return 50;
  }

  static List<int> buildCruiseClimbLevels(double initialFL, double targetFL) {
    final start = clampCruiseFL(initialFL).toInt();
    final end = clampCruiseFL(targetFL).toInt();
    if (end <= start) return [end];

    final levels = <int>[];
    for (var fl = start; fl <= end; fl += cruiseClimbStepFl.toInt()) {
      levels.add(fl);
    }
    if (levels.last != end) levels.add(end);
    return levels;
  }

  /// Distance needed for a supersonic profile topping out at [targetFL].
  static double minSupersonicDistanceNm(double targetFL) =>
      estimateClimb(transonicStartFl * 100).distNm +
      transonicAccelNm +
      minSupersonicCruiseNm +
      estimateDescent(targetFL * 100).distNm;

  /// Cruise FL to plan for a sector (owner rule): if the distance allows a
  /// supersonic profile, the HIGHEST Non-RVSM supersonic level it allows
  /// (up to FL590) -- SimBrief's subsonic-airliner FL is ignored. Otherwise
  /// the sector is subsonic: SimBrief's planned FL if given (capped to what
  /// the distance allows), else the highest subsonic FL that fits.
  static double plannedCruiseFl(
    double distanceNm, {
    String? direction,
    double? simbriefFl,
    bool lowSupersonic = false,
  }) {
    final levels = direction != null
        ? nonRvsmValidFLs(direction)
        : [...nonRvsmValidFLs('E'), ...nonRvsmValidFLs('W')];
    final supersonic =
        levels
            .where(
              (fl) =>
                  fl >= supersonicMinFl &&
                  distanceNm >= minSupersonicDistanceNm(fl.toDouble()),
            )
            .toList()
          ..sort();
    if (supersonic.isNotEmpty) return supersonic.last.toDouble();
    // Subsonic sector. Highest level the distance allows, snapped down to
    // the RVSM semicircular rule (east odd: 290/310..., west even).
    final maxFit = _snapSubsonicDown(
      math.min(maxSubsonicFlForDistance(distanceNm), supersonicMinFl - 10),
      direction,
    );
    // Concorde cruises subsonic most efficiently around FL290 (M0.95), so
    // suggest that (or the highest level that fits, if lower). Low
    // supersonic is flown as high as fits below FL410.
    final suggested = lowSupersonic
        ? maxFit
        : math.min(maxFit, _snapSubsonicDown(subsonicFallbackFl, direction));
    // SimBrief's level is kept when it fits and is at least as good as the
    // suggestion; a lower SimBrief level (airliner-style) is raised to the
    // suggestion, a too-high one is lowered to what fits.
    if (simbriefFl != null && simbriefFl > 0) {
      return math.max(simbriefFl, suggested).clamp(0, maxFit).toDouble();
    }
    return suggested;
  }

  /// Highest FL <= [fl] that matches the semicircular rule below FL410
  /// (eastbound odd thousands, westbound even); unchanged if no direction.
  static double _snapSubsonicDown(double fl, String? direction) {
    if (direction == null) return fl;
    var v = (fl / 10).floor();
    final wantOdd = direction == 'E';
    if (v.isOdd != wantOdd) v -= 1;
    return math.max(v, 0) * 10.0;
  }

  /// Phase-by-phase trip fuel and time. Every phase is burn = fuel flow x
  /// phase time, with times from distance / ground speed (no wind):
  ///  supersonic: climb to FL240 -> transonic accel + climb to the
  ///    selected FL -> Mach 2 cruise at that FL -> decel/descent/approach.
  ///  subsonic (FL < 410, or the sector is too short for supersonic):
  ///    climb -> M0.95 cruise -> descent. The FL is lowered automatically
  ///    if the sector is too short to reach it.
  static CruiseMissionProfile buildCruiseMissionProfile(
    double plannedDistanceNM,
    double selectedCruiseFL, {
    bool includeTakeoff = true,
    double? towKg,
    PhaseWinds winds = PhaseWinds.calm,
    bool lowSupersonic = false,
  }) {
    final f = ConcordeConstants.fuel;
    final distanceNM = math.max(plannedDistanceNM, 0.0);
    final selectedFL = clampCruiseFL(selectedCruiseFL);

    var supersonic =
        selectedFL >= supersonicMinFl &&
        distanceNM >= minSupersonicDistanceNm(selectedFL);
    var capped = selectedFL >= supersonicMinFl && !supersonic;

    double targetFL;
    double initialFL;
    ProfileSegment climb;
    ProfileSegment accel;
    double accelKg;
    // Wind: climb and acceleration are flown for a fixed TIME (climb rate,
    // Mach build-up), so wind changes the ground they cover; cruise and
    // descent cover a fixed DISTANCE, so wind changes their time (and fuel).
    if (supersonic) {
      targetFL = selectedFL;
      initialFL = targetFL;
      climb = estimateClimb(transonicStartFl * 100, headwindKt: winds.climbKt);
      accel = ProfileSegment(
        timeH: transonicAccelTimeH,
        distNm: math.max(
          transonicAccelNm - winds.accelKt * transonicAccelTimeH,
          0,
        ),
      );
      accelKg = accel.timeH * f.transonicAccelFuelFlowKgH;
    } else {
      final wanted = selectedFL >= supersonicMinFl
          ? subsonicFallbackFl
          : selectedFL;
      final maxFl = maxSubsonicFlForDistance(distanceNM);
      targetFL = math.min(wanted, maxFl);
      if (targetFL < wanted) capped = true;
      initialFL = targetFL;
      climb = estimateClimb(targetFL * 100, headwindKt: winds.climbKt);
      accel = const ProfileSegment(timeH: 0, distNm: 0);
      accelKg = 0;
    }

    // Short sector flown low supersonic instead of M0.95 (owner setting).
    final lowSsMach = maxMachAtFl(targetFL);
    final lowSs =
        lowSupersonic && !supersonic && lowSsMach >= lowSupersonicMinMach;

    final stillDescent = estimateDescent(targetFL * 100);
    final descentGs = stillDescent.timeH > 0
        ? stillDescent.distNm / stillDescent.timeH
        : 330.0;
    final descent = ProfileSegment(
      timeH: stillDescent.distNm / math.max(descentGs - winds.descentKt, 150),
      distNm: stillDescent.distNm,
    );
    final cruiseNM = math.max(
      distanceNM - climb.distNm - accel.distNm - descent.distNm,
      0.0,
    );

    // A low supersonic climb accelerates in reheat above FL240: logged
    // ~33-35 t/h there (Dec 2026), the transonic acceleration rate.
    final reheatClimbH = lowSs
        ? math.max(
            climb.timeH - estimateClimb(transonicStartFl * 100).timeH,
            0.0,
          )
        : 0.0;
    final climbKg =
        (climb.timeH - reheatClimbH) * f.climbFuelFlowKgH +
        reheatClimbH * f.transonicAccelFuelFlowKgH +
        (includeTakeoff && distanceNM > 0 ? f.takeoffAllowanceKg : 0.0);

    // Weight term (Mach 2 phases only -- the only ones with logged data):
    // burn scales as (W / ref)^n, with W tracked down from the takeoff
    // weight as fuel burns. No takeoff weight -> reference weights.
    double weightFactor(double w, double ref) =>
        math.pow(math.max(w, 1.0) / ref, f.mach2WeightExponent).toDouble();
    var weightKg = towKg == null ? null : towKg - climbKg;
    if (supersonic && weightKg != null) {
      accelKg *= weightFactor(weightKg, f.mach2AccelRefWeightKg);
    }
    if (weightKg != null) weightKg -= accelKg;

    // Cruise: equal distance at each level from the initial to the final
    // FL (one level for a Mach 2 profile -- the sim reaches its cruise FL
    // during the acceleration). Integrated in <= 25 nm steps so the burn
    // follows the falling weight.
    final cruiseLevels = buildCruiseClimbLevels(initialFL, targetFL);
    final perLevelNm = cruiseNM / cruiseLevels.length;
    final cruiseSegments = cruiseLevels.map((fl) {
      final tasKT = math.max(
        lowSs
            ? lowSsMach * speedOfSoundKtAtFL(fl.toDouble())
            : cruiseTasKtForFL(fl.toDouble()),
        1.0,
      );
      final flowKgH = lowSs
          ? lowSupersonicFlowKgH(fl.toDouble(), lowSsMach)
          : cruiseFuelFlowKgHAtFL(fl.toDouble());
      // Ground speed through the air mass: the burn per hour is unchanged,
      // a headwind just takes longer over the same ground.
      final timeH = perLevelNm / math.max(tasKT - winds.cruiseKt, 150);
      var burnKg = 0.0;
      if (supersonic && weightKg != null) {
        final steps = math.max(1, (perLevelNm / 25).ceil());
        final stepH = timeH / steps;
        for (var i = 0; i < steps; i++) {
          final b =
              stepH *
              flowKgH *
              weightFactor(weightKg!, f.mach2CruiseRefWeightKg);
          burnKg += b;
          weightKg = weightKg! - b;
        }
      } else {
        burnKg = timeH * flowKgH;
      }
      return CruiseClimbSegment(
        fl: fl,
        distNm: perLevelNm,
        timeH: timeH,
        burnKg: burnKg,
        burnKgPerNm: perLevelNm > 0
            ? burnKg / perLevelNm
            : flowKgH / math.max(tasKT - winds.cruiseKt, 150),
        tasKt: tasKT,
      );
    }).toList();

    final cruiseTimeH = cruiseSegments.fold(0.0, (s, seg) => s + seg.timeH);
    final cruiseKg = cruiseSegments.fold(0.0, (s, seg) => s + seg.burnKg);
    final descentKg = descent.timeH * f.descentFuelFlowKgH;

    // Ground speed + headwind = true airspeed.
    final avgCruiseTasKt = cruiseTimeH > 0
        ? cruiseNM / cruiseTimeH + winds.cruiseKt
        : (lowSs
              ? lowSsMach * speedOfSoundKtAtFL(targetFL)
              : cruiseTasKtForFL(targetFL));
    final avgCruiseBurnKgPerNm = cruiseNM > 0
        ? cruiseKg / cruiseNM
        : (lowSs
                  ? lowSupersonicFlowKgH(targetFL, lowSsMach)
                  : cruiseFuelFlowKgHAtFL(targetFL)) /
              math.max(avgCruiseTasKt, 1.0);

    return CruiseMissionProfile(
      climb: climb,
      accel: accel,
      cruise: ProfileSegment(timeH: cruiseTimeH, distNm: cruiseNM),
      descent: descent,
      cruiseSegments: cruiseSegments,
      climbKg: climbKg,
      accelKg: accelKg,
      cruiseKg: cruiseKg,
      descentKg: descentKg,
      tripKg: climbKg + accelKg + cruiseKg + descentKg,
      totalTimeH: climb.timeH + accel.timeH + cruiseTimeH + descent.timeH,
      avgCruiseBurnKgPerNm: avgCruiseBurnKgPerNm,
      avgCruiseTasKt: avgCruiseTasKt,
      initialCruiseFl: initialFL.toInt(),
      targetCruiseFl: targetFL.toInt(),
      selectedCruiseFl: selectedFL.toInt(),
      supersonic: supersonic,
      flCappedForDistance: capped,
      winds: winds,
      lowSupersonic: lowSs,
      cruiseMach: supersonic
          ? ConcordeConstants.speeds.cruiseMach
          : (lowSs
                ? lowSsMach
                : (targetFL >= 250
                      ? subsonicCruiseMach
                      : math.max(0.55, subsonicCruiseMach * targetFL / 250))),
    );
  }

  /// Alternate fuel: a subsonic diversion profile (climb, M0.95 cruise,
  /// descent -- capped to a sensible level for the distance) plus a
  /// missed-approach allowance.
  static double alternateFuelKg(double alternateNm) {
    if (alternateNm <= 0) return 0.0;
    final profile = buildCruiseMissionProfile(
      alternateNm,
      subsonicFallbackFl,
      includeTakeoff: false,
    );
    return profile.tripKg + ConcordeConstants.fuel.missedApproachKg;
  }

  static BlockFuelBreakdown blockFuelKg(BlockFuelInputs inputs) {
    final altKg = alternateFuelKg(math.max(inputs.alternateNm ?? 0.0, 0.0));
    final contKg =
        inputs.tripKg * math.max((inputs.contingencyPct ?? 0.0) / 100.0, 0.0);
    final taxiKg = math.max(inputs.taxiKg ?? 0.0, 0.0);
    final reserveKg = math.max(inputs.finalReserveKg ?? 0.0, 0.0);
    return BlockFuelBreakdown(
      tripKg: inputs.tripKg,
      taxiKg: taxiKg,
      contingencyKg: contKg,
      finalReserveKg: reserveKg,
      alternateKg: altKg,
      blockKg: inputs.tripKg + taxiKg + contKg + reserveKg + altKg,
    );
  }

  /// Weights from payload + fuel. Fuel above tank capacity can't be
  /// loaded, so it's capped; taxi fuel is burned before the takeoff roll.
  static WeightSummary computeWeights({
    required double paxKg,
    required double plannedFuelKg,
    required double taxiKg,
    required double tripKg,
  }) {
    final w = ConcordeConstants.weights;
    final zfw = w.oewKg + paxKg;
    final fob = math.min(math.max(plannedFuelKg, 0.0), w.fuelCapacityKg);
    final ramp = zfw + fob;
    final tow = ramp - math.min(taxiKg, fob);
    return WeightSummary(
      zfw: zfw,
      fuelOnBoard: fob,
      plannedFuel: plannedFuelKg,
      ramp: ramp,
      tow: tow,
      lw: math.max(zfw, tow - tripKg),
      pax: paxKg,
    );
  }

  /// Endurance from fuel actually on board (capped at capacity): the trip
  /// fuel lasts the planned ETE, anything left over lasts at holding fuel
  /// flow. Required = ETE + (contingency + alternate + final reserve) at
  /// holding flow. Fails when capacity caps the load below block fuel.
  static FuelEndurance computeEndurance({
    required BlockFuelBreakdown fuel,
    required double fuelOnBoardKg,
    required double eteH,
  }) {
    final hold = ConcordeConstants.fuel.holdingFuelFlowKgH;
    final airborne = math.max(0.0, fuelOnBoardKg - fuel.taxiKg);
    final tripRate = eteH > 0 && fuel.tripKg > 0 ? fuel.tripKg / eteH : hold;
    final enduranceH = airborne <= fuel.tripKg
        ? airborne / tripRate
        : eteH + (airborne - fuel.tripKg) / hold;
    final reserves =
        fuel.contingencyKg + fuel.alternateKg + fuel.finalReserveKg;
    return FuelEndurance(
      airborneFuelKg: airborne,
      enduranceH: enduranceH,
      requiredH: eteH + reserves / hold,
    );
  }

  static AlternateStatus alternateStatus({
    required String alternateIcao,
    required String arrivalIcao,
    required bool alternateResolved,
    required double alternateNm,
  }) {
    if (alternateIcao.trim().isEmpty) return AlternateStatus.missing;
    if (alternateIcao == arrivalIcao) return AlternateStatus.sameAsArrival;
    if (!alternateResolved) return AlternateStatus.unknownAirport;
    if (alternateNm > ConcordeConstants.fuel.maxSensibleAlternateNm) {
      return AlternateStatus.tooFar;
    }
    return AlternateStatus.ok;
  }

  /// Planned distance when only the two airports are known: great circle
  /// plus a typical airway inefficiency (~4%) plus SID/STAR/approach track
  /// miles (~40 nm) the great circle doesn't cover.
  static const double routeInefficiencyFactor = 1.04;
  static const double terminalProceduresNm =
      TerminalAllowance.defaultDepNm + TerminalAllowance.defaultArrNm;

  static double estimatedRouteDistanceNm(double greatCircleNm) =>
      greatCircleNm <= 0
      ? 0
      : greatCircleNm * routeInefficiencyFactor + terminalProceduresNm;

  /// Classifies the aircraft's current fuel-burn phase from live telemetry,
  /// so a live "estimated air time" readout can use the real hourly fuel
  /// flow for what the aircraft is actually doing right now (climbing,
  /// in reheat, level cruise, or descending) instead of one flat number.
  /// Reheat is read directly from the sim rather than inferred, since
  /// [TelemetryModel.reheatActive] is a genuine per-engine signal.
  ///
  /// [altitudeFt] is height ABOVE GROUND (not sea level), so a parked
  /// aircraft at a high airport isn't read as airborne; [onGround] (the
  /// sim's own flag) wins when given.
  static FlightBurnPhase classifyBurnPhase({
    required double altitudeFt,
    required double vsFpm,
    required List<bool> reheatActive,
    bool? onGround,
  }) {
    if (onGround == true || altitudeFt < 1000) return FlightBurnPhase.ground;
    if (reheatActive.any((r) => r)) return FlightBurnPhase.reheatAccel;
    if (vsFpm > 300) return FlightBurnPhase.climb;
    if (vsFpm < -300) return FlightBurnPhase.descent;
    return FlightBurnPhase.cruise;
  }

  /// Real 4-engine fuel flow (kg/h) for the given phase, FL-sensitive for
  /// cruise (see [cruiseFuelFlowKgHAtFL]). Used to project "estimated air
  /// time" from current fuel + current phase/altitude, rather than naively
  /// dividing by whatever the instantaneous sim fuel-flow reading is (which
  /// is noisy/unrepresentative mid-climb or mid-reheat-burst).
  static double phaseFuelFlowKgH(FlightBurnPhase phase, double currentFL) {
    switch (phase) {
      case FlightBurnPhase.ground:
        return ConcordeConstants.fuel.idleFuelFlowKgH;
      case FlightBurnPhase.climb:
        return ConcordeConstants.fuel.climbFuelFlowKgH;
      case FlightBurnPhase.reheatAccel:
        return ConcordeConstants.fuel.reheatFuelFlowKgH;
      case FlightBurnPhase.descent:
        return ConcordeConstants.fuel.descentFuelFlowKgH;
      case FlightBurnPhase.cruise:
        return cruiseFuelFlowKgHAtFL(currentFL);
    }
  }

  static double weightScale(double actual, double reference) {
    if (actual <= 0 || reference <= 0) return 1.0;
    return math.sqrt(actual / reference);
  }

  /// Takeoff speeds. Stall-referenced speeds scale with sqrt(weight)
  /// (lift = weight at a fixed CL). Reference at MTOW (DC Designs manual
  /// takeoff at 185,066 kg): V1 170 / VR 190 / lift-off ~210-220 kt, so V2
  /// 220. Floors keep V1 above VMCG and V2 above 1.1 VMCA. On wet /
  /// contaminated runways V1 is reduced (less braking available), never
  /// below the floor and always V1 <= VR <= V2.
  static TakeoffSpeeds computeTakeoffSpeeds(
    double towKg, {
    RunwayCondition condition = RunwayCondition.dry,
  }) {
    final s = weightScale(towKg, ConcordeConstants.weights.mtowKg);
    final v2 = math.max(185.0, (220.0 * s).roundToDouble());
    final vr = math.min(v2, math.max(165.0, (190.0 * s).roundToDouble()));
    final v1Reduction = switch (condition) {
      RunwayCondition.dry => 0.0,
      RunwayCondition.wet => 8.0,
      RunwayCondition.contaminated => 15.0,
    };
    final v1 = math.min(
      vr,
      math.max(130.0, (170.0 * s).roundToDouble() - v1Reduction),
    );
    return TakeoffSpeeds(v1: v1, vr: vr, v2: v2);
  }

  /// Landing speeds.
  ///
  /// - VREF: Datum threshold speed at zero wind. Scales with sqrt(weight):
  ///   162 kt at MLW (111,130 kg) down to ~150 kt at 96 t per Concorde Flying Manual
  ///   performance tables.
  /// - VTT (Target Threshold Speed): Target crossing speed over the threshold (50 ft).
  ///   Standard Concorde procedure is VREF + 7 kt, plus half the headwind and gust increment
  ///   clamped to max +10 kt.
  /// - VAPP (Approach Speed): Standard fixed intermediate approach speed on the
  ///   glideslope down to 800 ft RA (fixed at 190 kt IAS per Concorde Flying Manual).
  static LandingSpeeds computeLandingSpeeds(
    double lwKg, {
    double? headwindKt,
    double gustIncrementKt = 0,
  }) {
    final s = weightScale(lwKg, ConcordeConstants.weights.mlwKg);
    final vref = math.max(
      140.0,
      (ConcordeConstants.speeds.vrefAtMlwKt * s).roundToDouble(),
    );
    final windAdditive =
        (math.max(headwindKt ?? 0.0, 0.0) / 2 + math.max(gustIncrementKt, 0.0))
            .clamp(0.0, 10.0);
    final vtt = (vref + ConcordeConstants.speeds.vttAdditiveKt + windAdditive)
        .roundToDouble();
    final vapp = ConcordeConstants.speeds.fixedVappKt;
    return LandingSpeeds(vref: vref, vtt: vtt, vapp: vapp);
  }

  static double? qnhToHpa(MetarQnh? qnh) {
    if (qnh == null) return null;
    if (qnh.unit == "hPa") return qnh.value;
    return qnh.value * 33.8638866667;
  }

  static double isaTempCAtElevationFt(double elevationFt) {
    return 15 - 1.98 * (elevationFt / 1000);
  }

  /// Pressure altitude (ft): field elevation corrected by QNH at the
  /// standard ~30 ft per hPa (field elevation alone without a QNH).
  static double pressureAltitudeFt(double elevationFt, double? qnhHpa) =>
      qnhHpa == null ? elevationFt : elevationFt + (1013.25 - qnhHpa) * 30;

  /// ISA pressure ratio delta = p/p0 at a pressure altitude (troposphere).
  static double pressureRatio(double pressureAltFt) =>
      math.pow(1 - 6.8756e-6 * pressureAltFt, 5.2559).toDouble();

  /// Air density ratio sigma = rho/rho0 = delta / theta from pressure
  /// altitude and outside air temperature (ISA temperature when unknown).
  static double densityRatio(double pressureAltFt, double? oatC) {
    final oat = oatC ?? isaTempCAtElevationFt(pressureAltFt);
    return pressureRatio(pressureAltFt) * 288.15 / (oat + 273.15);
  }

  /// Multiplier on the sea-level / ISA / calm / dry base distance.
  ///
  /// Physics, not rule-of-thumb percentages (see `docs/HOW_IT_WORKS.md`):
  ///  - density: takeoff ground roll ~ W^2/(rho*T) with T ~ sigma^n, so
  ///    x (1/sigma)^(1+n); landing roll ~ V_TAS^2 ~ W/rho, so x 1/sigma.
  ///    Split into a pressure part (1/delta) and a temperature part
  ///    (theta) whose product is the density effect.
  ///  - wind: roll ~ ground speed^2, so x ((V - w)/V)^2 with V the
  ///    lift-off / VREF true airspeed and w the CS-25.105 factored wind
  ///    (50% of a headwind, 150% of a tailwind, gust-inclusive tailwind).
  ///  - surface: wet x1.15, contaminated x1.30 takeoff / x1.40 landing.
  static Map<String, dynamic> runwayLengthCorrectionFactor(
    String phase,
    RunwayEnvironmentInputs? env, {
    double referenceIasKt = 200,
  }) {
    final r = ConcordeConstants.runway;
    final takeoff = phase == "takeoff";
    final runwayElevFt = env?.runwayElevFt ?? 0.0;
    final qnhHpa = qnhToHpa(env?.qnh);
    final pressureAltFt = pressureAltitudeFt(runwayElevFt, qnhHpa);
    final isaTempC = isaTempCAtElevationFt(pressureAltFt);
    final oatC = env?.oatC;
    final headwindKt = env?.headwindKt;

    final exponent = takeoff ? 1 + r.thrustLapseExponent : 1.0;
    final delta = pressureRatio(pressureAltFt);
    final theta = ((oatC ?? isaTempC) + 273.15) / 288.15;
    final thetaIsa = (isaTempC + 273.15) / 288.15;
    final sigma = delta / theta;
    // Pressure part at ISA temperature; temperature part = deviation from
    // ISA. Product = (1/sigma)^exponent.
    final pressureMul = math.pow(thetaIsa / delta, exponent).toDouble();
    final temperatureMul = math.pow(theta / thetaIsa, exponent).toDouble();

    // Factored wind along the runway (+ = helps).
    final tailwindKt = env?.tailwindKt;
    double windKt = 0;
    if (tailwindKt != null && tailwindKt > 0) {
      windKt = -r.tailwindPenalty * tailwindKt;
    } else if (headwindKt != null) {
      windKt = headwindKt >= 0
          ? r.headwindCredit * headwindKt
          : r.tailwindPenalty * headwindKt;
    }
    final tasKt = referenceIasKt / math.sqrt(sigma);
    final windMul = math
        .pow(((tasKt - windKt) / tasKt).clamp(0.5, 2.0), 2)
        .toDouble();

    final condition = env?.condition ?? RunwayCondition.dry;
    final surfaceMul = switch (condition) {
      RunwayCondition.dry => 1.0,
      RunwayCondition.wet => 1.15,
      RunwayCondition.contaminated => takeoff ? 1.30 : 1.40,
    };

    final factor = pressureMul * temperatureMul * windMul * surfaceMul;

    return {
      "factor": factor,
      "breakdownPct": {
        "pressure": pressureMul - 1,
        "temperature": temperatureMul - 1,
        "wind": windMul - 1,
        "surface": surfaceMul - 1,
        "total": factor - 1,
      },
      "inputs": {
        "runway_elev_ft": runwayElevFt,
        "pressure_alt_ft": pressureAltFt,
        "isa_temp_c": isaTempC,
        "oat_c": oatC,
        "headwind_kt": headwindKt,
        "density_ratio": sigma,
        "factored_wind_kt": windKt,
        "reference_tas_kt": tasKt,
      },
    };
  }

  /// Runway width / crosswind / tailwind / airfield altitude hard limits
  /// from the BA Concorde Flying Manual Vol II, 01.01.02 -- shared by
  /// takeoff and landing. Each check defaults to true (not violated) when
  /// its input is null; the UI separately flags missing wind data.
  static ({bool widthOk, bool altitudeOk, bool crosswindOk, bool tailwindOk})
  _checkHardLimits(double? runwayWidthFt, RunwayEnvironmentInputs? env) {
    final r = ConcordeConstants.runway;
    final widthOk =
        runwayWidthFt == null || runwayWidthFt >= r.minRunwayWidthFt;
    final elevFt = env?.runwayElevFt;
    final altitudeOk =
        elevFt == null ||
        (elevFt >= r.minAirfieldAltFt && elevFt <= r.maxAirfieldAltFt);
    final crosswindKt = env?.crosswindKt;
    final crosswindOk =
        crosswindKt == null || crosswindKt.abs() <= r.maxCrosswindKt;
    final tailwindKt = env?.tailwindKt;
    final tailwindOk = tailwindKt == null || tailwindKt <= r.maxTailwindKt;
    return (
      widthOk: widthOk,
      altitudeOk: altitudeOk,
      crosswindOk: crosswindOk,
      tailwindOk: tailwindOk,
    );
  }

  static RunwayFeasibility _feasibility({
    required String phase,
    required double runwayLengthM,
    required double baseRequired,
    required RunwayEnvironmentInputs? env,
    required double? runwayWidthFt,
    required double referenceIasKt,
  }) {
    final correction = runwayLengthCorrectionFactor(
      phase,
      env,
      referenceIasKt: referenceIasKt,
    );
    final factor = correction["factor"] as double;
    final required = baseRequired * factor;
    final limits = _checkHardLimits(runwayWidthFt, env);
    // Narrow runway width is a caution, not a hard reject: it's surfaced to
    // the crew via widthOk but doesn't gate feasibility.
    return RunwayFeasibility(
      baseRequiredLengthMEst: baseRequired,
      requiredLengthMEst: required,
      runwayLengthM: runwayLengthM,
      marginal:
          runwayLengthM >= required &&
          runwayLengthM <
              required * (1 + ConcordeConstants.runway.marginalMarginFrac),
      feasible:
          runwayLengthM >= required &&
          limits.altitudeOk &&
          limits.crosswindOk &&
          limits.tailwindOk,
      correctionFactor: factor,
      correctionBreakdownPct: Map<String, double>.from(
        correction["breakdownPct"],
      ),
      correctionInputs: Map<String, dynamic>.from(correction["inputs"]),
      widthOk: limits.widthOk,
      altitudeOk: limits.altitudeOk,
      crosswindOk: limits.crosswindOk,
      tailwindOk: limits.tailwindOk,
      windDataAvailable: env?.windDataAvailable ?? false,
      condition: env?.condition ?? RunwayCondition.dry,
    );
  }

  /// Takeoff distance scales with weight squared: lift-off speed^2 is
  /// proportional to weight and the available acceleration (thrust/weight)
  /// is inversely proportional to it, so ground roll ~ W^2 (Anderson eq.
  /// 6.95). Anchored at 2,743 m at MTOW, sea level, ISA, calm, reheat (DC
  /// Designs manual -- matches the sim; the real aircraft's 3,410-3,600 m is
  /// to the 35 ft screen). Without reheat, x reheat/dry thrust (~1.19);
  /// whether that fits is left to the runway-length comparison.
  static RunwayFeasibility takeoffFeasibleM(
    double runwayLengthM,
    double takeoffWeightKg, {
    RunwayEnvironmentInputs? env,
    bool useReheat = true,
    double? runwayWidthFt,
  }) {
    final r = ConcordeConstants.runway;
    final ratio = (takeoffWeightKg / ConcordeConstants.weights.mtowKg).clamp(
      0.5,
      1.2,
    );
    final thrustFactor = useReheat ? 1.0 : r.reheatThrustLbf / r.dryThrustLbf;
    final baseRequired = r.minTakeoffMAtMtow * ratio * ratio * thrustFactor;
    return _feasibility(
      phase: "takeoff",
      runwayLengthM: runwayLengthM,
      baseRequired: baseRequired,
      env: env,
      runwayWidthFt: runwayWidthFt,
      // Lift-off is around V2 (DC manual: 210-220 kt at MTOW).
      referenceIasKt: computeTakeoffSpeeds(takeoffWeightKg).v2,
    );
  }

  /// Landing distance ~ VREF^2 / deceleration, and VREF^2 ~ weight, so it
  /// scales roughly linearly with weight; the slight extra exponent covers
  /// the longer air distance at higher approach speeds. Anchored at
  /// 2,200 m at MLW.
  static RunwayFeasibility landingFeasibleM(
    double runwayLengthM,
    double landingWeightKg, {
    RunwayEnvironmentInputs? env,
    double? runwayWidthFt,
  }) {
    final ratio = (landingWeightKg / ConcordeConstants.weights.mlwKg).clamp(
      0.6,
      1.3,
    );
    final baseRequired =
        ConcordeConstants.runway.minLandingMAtMlw * math.pow(ratio, 1.15);
    return _feasibility(
      phase: "landing",
      runwayLengthM: runwayLengthM,
      baseRequired: baseRequired.toDouble(),
      env: env,
      runwayWidthFt: runwayWidthFt,
      referenceIasKt: computeLandingSpeeds(landingWeightKg).vref,
    );
  }

  /// Runway environment (pressure, temperature, wind components, surface)
  /// from a raw METAR for a runway heading (true). Wind conventions:
  ///  - no METAR / no wind group -> wind unknown (null), flagged in the UI;
  ///  - VRB wind -> worst case: full speed as tailwind and crosswind;
  ///  - gusts -> gust speed used for the crosswind and tailwind limits.
  static RunwayEnvironmentInputs runwayEnvFromMetar({
    required String metar,
    required double runwayHeadingDeg,
    double? runwayElevFt,
    RunwayConditionMode conditionMode = RunwayConditionMode.auto,
  }) {
    final wind = MetarParser.parseWind(metar);
    final steady = wind.windSpeedKt;
    final gust = math.max(wind.windGustKt ?? 0.0, steady ?? 0.0);
    final gustIncrement = steady == null ? 0.0 : gust - steady;

    double? head;
    double? cross;
    double? tail;
    if (steady != null) {
      if (wind.windDirDeg == null) {
        head = steady >= 3 ? -steady : 0.0;
        cross = steady >= 3 ? gust : 0.0;
        tail = steady >= 3 ? gust : 0.0;
      } else {
        final rad = (wind.windDirDeg! - runwayHeadingDeg) * math.pi / 180;
        head = steady * math.cos(rad);
        cross = (gust * math.sin(rad)).abs();
        tail = math.max(0.0, -gust * math.cos(rad));
      }
    }

    final qnh = MetarParser.parseQnh(metar);
    return RunwayEnvironmentInputs(
      runwayElevFt: runwayElevFt,
      qnh: qnh,
      oatC: MetarParser.parseTempC(metar),
      headwindKt: head,
      crosswindKt: cross,
      tailwindKt: tail,
      gustIncrementKt: gustIncrement,
      condition: resolveRunwayCondition(conditionMode, metar),
      windDataAvailable: steady != null,
    );
  }

  static RunwayCondition resolveRunwayCondition(
    RunwayConditionMode mode,
    String metar,
  ) => switch (mode) {
    RunwayConditionMode.dry => RunwayCondition.dry,
    RunwayConditionMode.wet => RunwayCondition.wet,
    RunwayConditionMode.contaminated => RunwayCondition.contaminated,
    RunwayConditionMode.auto => MetarParser.inferRunwayCondition(metar),
  };
}
