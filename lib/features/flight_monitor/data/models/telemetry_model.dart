class TelemetryModel {
  final int timestamp;

  // Basic parameters
  /// Altitude above mean sea level (ft).
  final double altitude;

  /// Altimeter reading (ft) -- baro-corrected, matches the cockpit gauge. For
  /// DISPLAY only; all maths uses [altitude] (true MSL, comparable with
  /// airport elevations). Falls back to [altitude] on older bridges/recordings.
  final double altitudeIndicated;
  final double ias;
  final double tas;
  final double gs;
  final double heading;
  final double vs;
  final double pitch;
  final double roll;
  final double latitude;
  final double longitude;
  final double gForce;
  final double gearPosition;
  final int flapsPosition;
  final String zuluTime;

  // Concorde parameters
  final double mach;
  final double tat;
  final double cgPct;
  final double cgAftLimit;
  final double cgFwdLimit;
  final double fuelBurnTotal;

  /// Per-engine fuel flow (kg/h), engines 1-4. Empty from older bridges.
  final List<double> engineFuelFlowKgH;
  final List<bool> reheatActive;
  final List<double> throttlePct;
  final double snootAngle;

  // Fuel tank levels, as sent by the bridge: 0-100 percent (NOT a 0-1
  // fraction — divide by 100 before treating as a fill fraction).
  final double fuelLeftTank;
  final double fuelRightTank;
  final double fuelCenterTank;
  final double fuelTrimForward;
  final double fuelTrimAft;

  /// Real per-tank fuel weight in kg, keyed by tank id ('1'..'11', '5A',
  /// '7A') — read directly from MSFS's FUELSYSTEM TANK WEIGHT:N
  /// SimVar for each of the Concorde's 13 tanks. Empty on older recordings
  /// made before this was added, or if the bridge/aircraft doesn't expose
  /// it (see [ConcordeFuelSchematic.computeTankFills], which falls back to
  /// the aggregate 5-channel approximation above when a tank is missing).
  final Map<String, double> fuelTanksKg;

  // Landing touchdown events
  final bool isLanding;
  final double touchdownVS;
  final double touchdownPitch;
  final double touchdownGForce;

  /// SIM_ON_GROUND, straight from the sim -- ground-contact truth, not
  /// inferred from altitude/speed. Used alongside the IAS/VS thresholds to
  /// confirm a takeoff (so a rejected-takeoff-roll bump that briefly spikes
  /// VS while still on the ground can't false-trigger flight logging).
  final bool onGround;

  /// Sim TOTAL WEIGHT (kg), outside air temperature (C), wind (from, deg
  /// true / kt) and SIMULATION RATE. Null from bridges older than v6.2.0.
  /// Logged for fuel-model calibration.
  final double? grossWeightKg, oatC, windDirDeg, windKt, simRate;

  TelemetryModel({
    required this.timestamp,
    required this.altitude,
    double? altitudeIndicated,
    required this.ias,
    required this.tas,
    required this.gs,
    required this.heading,
    required this.vs,
    required this.pitch,
    required this.roll,
    required this.latitude,
    required this.longitude,
    required this.gForce,
    required this.gearPosition,
    required this.flapsPosition,
    required this.zuluTime,
    required this.mach,
    required this.tat,
    required this.cgPct,
    required this.cgAftLimit,
    required this.cgFwdLimit,
    required this.fuelBurnTotal,
    this.engineFuelFlowKgH = const [],
    required this.reheatActive,
    this.throttlePct = const [0.0, 0.0, 0.0, 0.0],
    required this.snootAngle,
    required this.fuelLeftTank,
    required this.fuelRightTank,
    required this.fuelCenterTank,
    required this.fuelTrimForward,
    required this.fuelTrimAft,
    this.fuelTanksKg = const {},
    required this.isLanding,
    required this.touchdownVS,
    required this.touchdownPitch,
    required this.touchdownGForce,
    this.onGround = false,
    this.grossWeightKg,
    this.oatC,
    this.windDirDeg,
    this.windKt,
    this.simRate,
  }) : altitudeIndicated = altitudeIndicated ?? altitude;

  /// Gear extension 0-100 %. The bridge sends MSFS's "percent over 100"
  /// (a 0-1 fraction); older/dev sources may send 0-100.
  /// True once MSFS has an actual flight loaded. In the sim's main menu /
  /// loading screens SimConnect still pushes frames, but with the aircraft
  /// at 0,0 and empty tanks -- treating those as a flight produced bogus
  /// alerts (CG AFT LIMIT, 8,000 NM to dest, negative fuel) and chimes.
  /// All four engines running (each burning fuel). Older bridges without
  /// per-engine flow fall back to the total: four idling Olympus engines
  /// burn well over 1,000 kg/h together.
  bool get allEnginesRunning {
    if (engineFuelFlowKgH.length >= 4) {
      return engineFuelFlowKgH.take(4).every((f) => f > 150);
    }
    return fuelBurnTotal > 1000;
  }

  bool get flightLoaded {
    final atNullIsland = latitude.abs() < 0.1 && longitude.abs() < 0.1;
    final fuelKg = fuelTanksKg.values.fold<double>(0, (a, b) => a + b);
    final anyFuel = fuelTanksKg.isNotEmpty
        ? fuelKg > 500
        : (fuelLeftTank + fuelRightTank + fuelCenterTank) > 0;
    return !atNullIsland && anyFuel;
  }

  double get gearPct => gearPosition <= 1.0 ? gearPosition * 100 : gearPosition;

  /// Height above an airfield (ft): altitude minus [fieldElevationFt] from
  /// the airport database (departure / arrival airport), or plain altitude
  /// when the elevation is unknown.
  double heightAboveGround({double? fieldElevationFt}) =>
      altitude - (fieldElevationFt ?? 0);

  String get gearLabel =>
      gearPct <= 1 ? 'UP' : (gearPct >= 99 ? 'DOWN' : 'TRANSIT');

  /// Nose/visor droop 0-100 % (same 0-1 fraction convention as gear).
  double get droopPct => snootAngle <= 1.0 ? snootAngle * 100 : snootAngle;

  /// Nearest Concorde nose detent: UP (visor up), 5° (takeoff/taxi) or
  /// 12.5° (landing), assuming the sim's 0-100 % travel maps linearly
  /// onto 0-12.5°.
  String get droopLabel {
    final deg = droopPct / 100 * 12.5;
    if (deg < 1.5) return 'UP';
    if (deg < 8.75) return '5°';
    return '12.5°';
  }

  factory TelemetryModel.empty() {
    return TelemetryModel(
      timestamp: 0,
      altitude: 0.0,
      ias: 0.0,
      tas: 0.0,
      gs: 0.0,
      heading: 0.0,
      vs: 0.0,
      pitch: 0.0,
      roll: 0.0,
      latitude: 0.0,
      longitude: 0.0,
      gForce: 1.0,
      gearPosition: 0.0,
      flapsPosition: 0,
      zuluTime: "00:00:00",
      mach: 0.0,
      tat: 15.0,
      cgPct: 53.0,
      cgAftLimit: 59.0,
      cgFwdLimit: 52.0,
      fuelBurnTotal: 0.0,
      reheatActive: const [false, false, false, false],
      throttlePct: const [0.0, 0.0, 0.0, 0.0],
      snootAngle: 0.0,
      fuelLeftTank: 0.0,
      fuelRightTank: 0.0,
      fuelCenterTank: 0.0,
      fuelTrimForward: 0.0,
      fuelTrimAft: 0.0,
      isLanding: false,
      touchdownVS: 0.0,
      touchdownPitch: 0.0,
      touchdownGForce: 0.0,
      onGround: true,
    );
  }

  factory TelemetryModel.fromJson(Map<String, dynamic> json) {
    final basic = json['basic'] ?? {};
    final concorde = json['concorde'] ?? {};
    final fuelTanks = concorde['fuelTanks'] ?? {};
    final events = json['events'] ?? {};

    return TelemetryModel(
      timestamp: json['timestamp'] ?? 0,
      altitude: (basic['altitude'] ?? 0.0).toDouble(),
      altitudeIndicated: (basic['altitudeIndicated'] as num?)?.toDouble(),
      ias: (basic['ias'] ?? 0.0).toDouble(),
      tas: (basic['tas'] ?? 0.0).toDouble(),
      gs: (basic['gs'] ?? 0.0).toDouble(),
      heading: (basic['heading'] ?? 0.0).toDouble(),
      vs: (basic['vs'] ?? 0.0).toDouble(),
      pitch: (basic['pitch'] ?? 0.0).toDouble(),
      roll: (basic['roll'] ?? 0.0).toDouble(),
      latitude: (basic['latitude'] ?? 0.0).toDouble(),
      longitude: (basic['longitude'] ?? 0.0).toDouble(),
      gForce: (basic['gForce'] ?? 1.0).toDouble(),
      gearPosition: (basic['gearPosition'] ?? 0.0).toDouble(),
      flapsPosition: (basic['flapsPosition'] ?? 0).toInt(),
      zuluTime: basic['zuluTime'] ?? "00:00:00",
      mach: (concorde['mach'] ?? 0.0).toDouble(),
      tat: (concorde['tat'] ?? 0.0).toDouble(),
      cgPct: (concorde['cgPct'] ?? 0.0).toDouble(),
      cgAftLimit: (concorde['cgAftLimit'] ?? 59.0).toDouble(),
      cgFwdLimit: (concorde['cgFwdLimit'] ?? 52.0).toDouble(),
      fuelBurnTotal: (concorde['fuelBurnTotal'] ?? 0.0).toDouble(),
      engineFuelFlowKgH: [
        for (final v in (concorde['engineFuelFlowKgH'] as List? ?? const []))
          (v as num).toDouble(),
      ],
      reheatActive: List<bool>.from(
        concorde['reheatActive'] ?? [false, false, false, false],
      ),
      throttlePct:
          (concorde['throttlePct'] as List<dynamic>?)
              ?.map((v) => (v as num).toDouble())
              .toList() ??
          const [0.0, 0.0, 0.0, 0.0],
      snootAngle: (concorde['snootAngle'] ?? 0.0).toDouble(),
      fuelLeftTank: (fuelTanks['left'] ?? 0.0).toDouble(),
      fuelRightTank: (fuelTanks['right'] ?? 0.0).toDouble(),
      fuelCenterTank: (fuelTanks['center'] ?? 0.0).toDouble(),
      fuelTrimForward: (fuelTanks['trimForward'] ?? 0.0).toDouble(),
      fuelTrimAft: (fuelTanks['trimAft'] ?? 0.0).toDouble(),
      fuelTanksKg:
          (concorde['fuelTanksKg'] as Map<String, dynamic>?)?.map(
            (id, kg) => MapEntry(id, (kg as num).toDouble()),
          ) ??
          const {},
      isLanding: events['isLanding'] ?? false,
      touchdownVS: (events['touchdownVS'] ?? 0.0).toDouble(),
      touchdownPitch: (events['touchdownPitch'] ?? 0.0).toDouble(),
      touchdownGForce: (events['touchdownGForce'] ?? 0.0).toDouble(),
      onGround: events['onGround'] ?? false,
      grossWeightKg: (basic['grossWeightKg'] as num?)?.toDouble(),
      oatC: (basic['oatC'] as num?)?.toDouble(),
      windDirDeg: (basic['windDirDeg'] as num?)?.toDouble(),
      windKt: (basic['windKt'] as num?)?.toDouble(),
      simRate: (basic['simRate'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'timestamp': timestamp,
      'basic': {
        'altitude': altitude,
        'altitudeIndicated': altitudeIndicated,
        'ias': ias,
        'tas': tas,
        'gs': gs,
        'heading': heading,
        'vs': vs,
        'pitch': pitch,
        'roll': roll,
        'latitude': latitude,
        'longitude': longitude,
        'gForce': gForce,
        'gearPosition': gearPosition,
        'flapsPosition': flapsPosition,
        'zuluTime': zuluTime,
        'grossWeightKg': ?grossWeightKg,
        'oatC': ?oatC,
        'windDirDeg': ?windDirDeg,
        'windKt': ?windKt,
        'simRate': ?simRate,
      },
      'concorde': {
        'mach': mach,
        'tat': tat,
        'cgPct': cgPct,
        'cgAftLimit': cgAftLimit,
        'cgFwdLimit': cgFwdLimit,
        'fuelBurnTotal': fuelBurnTotal,
        'engineFuelFlowKgH': engineFuelFlowKgH,
        'reheatActive': reheatActive,
        'throttlePct': throttlePct,
        'snootAngle': snootAngle,
        'fuelTanks': {
          'left': fuelLeftTank,
          'right': fuelRightTank,
          'center': fuelCenterTank,
          'trimForward': fuelTrimForward,
          'trimAft': fuelTrimAft,
        },
        'fuelTanksKg': fuelTanksKg,
      },
      'events': {
        'isLanding': isLanding,
        'touchdownVS': touchdownVS,
        'touchdownPitch': touchdownPitch,
        'touchdownGForce': touchdownGForce,
        'onGround': onGround,
      },
    };
  }
}
