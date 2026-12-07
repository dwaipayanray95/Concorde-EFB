class ConcordeConstants {
  static const weights = _Weights();
  static const speeds = _Speeds();
  static const fuel = _Fuel();
  static const runway = _Runway();
}

class _Weights {
  const _Weights();
  // Source: BA Concorde Flying Manual Vol II, "Operating Limitations"
  // 01.01.01 "Maximum Permissible Weights" -- Start of Take-off 185,070 kg,
  // Landing 111,130 kg, Zero Fuel 92,080 kg.
  final double mtowKg = 185070;

  /// Maximum taxi (ramp) weight -- DC Designs manual spec: 187,000 kg.
  final double maxTaxiKg = 187000;
  final double mlwKg = 111130;
  final double fuelCapacityKg = 95681;
  final double oewKg = 78700;
  final int paxFullCount = 100;
  final double paxMassKg = 84;
}

class _Speeds {
  const _Speeds();
  final double cruiseMach = 2.04;
  final double cruiseTasKt = 1164;

  /// Maximum operating Mach number (BA Flying Manual: MMO 2.04).
  final double mmo = 2.04;

  /// Maximum landing-gear extended speed (kt IAS).
  final double vleKt = 270;

  /// Concorde datum landing reference speed at MLW (111,130 kg) with zero wind.
  /// Source: BAC/Aérospatiale Concorde Flight Operations Manual / BA Flying Manual
  /// (~162 kt at MLW down to ~150 kt at 96 t).
  final double vrefAtMlwKt = 162.0;

  /// Standard fixed glideslope / intermediate approach speed down to 800 ft RA.
  /// Source: Concorde Flying Manual normal RNA approach procedures (190 KIAS).
  final double fixedVappKt = 190.0;

  /// Standard target threshold speed increment above VREF (VTT = VREF + 7 kt + wind).
  final double vttAdditiveKt = 7.0;
}

class _Fuel {
  const _Fuel();

  // ---------------------------------------------------------------------
  // Phase model (4 engines combined). Supersonic phases are calibrated to
  // logged DC Designs Concorde flights (EFB logbook, Nov 2026: 10 Mach 2
  // sectors, 3 with per-point fuel). Measured in the sim:
  //   takeoff -> M0.95 (~FL285): ~9 min, ~65 nm, ~4.9 t
  //   M0.95 -> level at Mach 2 cruise FL: ~16 min, ~245 nm, ~9.1 t
  //   Mach 2 cruise at FL580-600: ~16 t/h (13.7 kg/nm); FL600+: ~14.5 t/h
  //   TOD -> touchdown: ~185 nm, ~3.3 t
  // Takeoff/climb and descent figures are deliberately left a little high
  // (subsonic sectors replay at ~+9%, Mach 2 sectors at ~+7%) so the plan
  // errs on the safe side. Refit from exported logbook data, not guesses.
  // ---------------------------------------------------------------------

  /// Engines at ground idle (4 x ~1,100 kg/h) -- taxi and Flight Monitor
  /// "on ground" phase.
  final double idleFuelFlowKgH = 4400.0;

  /// Subsonic climb (dry power) to the transonic acceleration level.
  final double climbFuelFlowKgH = 26000.0;

  /// Initial climb in full reheat after lift-off, added to the departure
  /// climb only (not to an alternate climb-out). The takeoff roll itself is
  /// in the taxi fuel: logged taxi + roll burned 1.8-2.8 t (Dec 2026, 6
  /// flights), inside the 2.5 t taxi default. Was 2 t, which counted the
  /// roll twice (logged climbs came in 1-3 t under plan); 1 t keeps a
  /// small margin -- with 0 a Mach 2 sector replayed 6 % short.
  final double takeoffAllowanceKg = 1000.0;

  /// Transonic acceleration M0.95 -> Mach 2 AND the climb to the cruise
  /// FL (reheat on to ~M1.7, then max-dry climb). Logged average ~34 t/h
  /// over ~16 min (9.1 t). Full sea-level reheat (~90 t/h) is far higher
  /// than what the engines burn at altitude, so it is NOT used here.
  final double transonicAccelFuelFlowKgH = 34000.0;

  /// Full-reheat sea-level figure (4 x 22,500 kg/h) -- only used by the
  /// live Flight Monitor when reheat is actually lit.
  final double reheatFuelFlowKgH = 90000.0;

  /// Steady Mach 2 cruise, interpolated by FL. Logged: ~16.1 t/h at
  /// FL580-600, ~14.5 t/h above FL600, 20+ t/h below FL560 (where the
  /// sim is still climbing at Mach 2).
  final double supersonicCruiseFuelFlowKgHAtFl500 = 21000.0;
  /// FL600 raised from 15.0 t/h (Dec 2026): with fuel rebuilt from the
  /// sim's total weight, two FL590 sectors cruised at +4-7 % over plan
  /// (FL570 matched).
  final double supersonicCruiseFuelFlowKgHAtFl600 = 15900.0;

  /// Weight term for the Mach 2 phases (applied when the planner passes a
  /// takeoff weight). The flows above were measured at these average
  /// weights; burn scales as (W / ref)^exponent. Logged cruise data
  /// (118-135 t) gives ~0.6 over a narrow range; Breguet theory (constant
  /// L/D) gives 1.0. 1.0 is used so heavy sectors -- beyond the logged
  /// range -- err on the side of more fuel. Refit once heavy flights with
  /// the sim's own TOTAL WEIGHT are logged.
  final double mach2CruiseRefWeightKg = 126000.0;
  final double mach2AccelRefWeightKg = 140000.0;
  final double mach2WeightExponent = 1.0;

  /// Subsonic cruise (M0.95, FL250-FL390): Concorde is inefficient
  /// subsonic -- ~15 t/h at ~550 kt TAS ~= 27 kg/nm.
  final double subsonicCruiseFuelFlowKgH = 15000.0;

  /// Deceleration + descent + approach average. Idle descent can be as low
  /// as ~4.5 t/h ("as low as 10,000 lb/h" per the manual), but the
  /// approach is flown on the back of the drag curve at high thrust, so
  /// the whole-phase average is higher.
  final double descentFuelFlowKgH = 8500.0;

  /// Holding / reserve burn: 30 min subsonic hold ~= 6,000 kg.
  final double holdingFuelFlowKgH = 12000.0;

  /// Missed approach + go-around allowance added to the alternate leg.
  final double missedApproachKg = 1000.0;

  final int reheatMinutesCap = 25;

  /// Standard BA/AF Concorde final reserve (30 min hold) = 6,000 kg.
  final double defaultFinalReserveKg = 6000.0;

  /// Alternates beyond this are flagged as outside a sensible diversion
  /// range for Concorde dispatch.
  final double maxSensibleAlternateNm = 500.0;
}

class _Runway {
  const _Runway();

  /// Required takeoff runway at MTOW, sea level, ISA, no wind, reheat:
  /// 2,743 m per the DC Designs Concorde manual's worked example (the sim
  /// this app is built for). The real aircraft's published "runway
  /// requirement with maximum load" was 3,600 m (11,800 ft).
  final int minTakeoffMAtMtow = 2743;
  final int minLandingMAtMlw = 2200;

  /// Thrust lapse with air density, T ~ sigma^n. Ground roll ~ W^2 /
  /// (rho * T) (Anderson, "Aircraft Performance and Design", eq. 6.95;
  /// Raymer, "Aircraft Design" 17.8), so takeoff distance scales with
  /// (1/sigma)^(1+n). n = 1.0 is the conservative end of the 0.7-1.0
  /// turbojet range and reproduces an owner-flown sim takeoff at HAAB
  /// (166.4 t, 7,617 ft, 21 C, Q1028, ~7 kt headwind: lift-off at the end of
  /// the 3,800 m runway; model says ~3,800 m). Tune with logged takeoffs.
  final double thrustLapseExponent = 1.0;

  /// Olympus 593 Mk 610 static thrust per engine: 38,050 lbf with reheat,
  /// 32,000 lbf dry (Rolls-Royce figures via Grace's Guide / Heritage
  /// Concorde). Ground roll ~ 1/thrust, so a dry takeoff needs ~1.19x the
  /// runway. Real Concorde always took off with reheat.
  final double reheatThrustLbf = 38050;
  final double dryThrustLbf = 32000;

  /// Reported wind credit, CS-25.105(d)(1) / FAR 25.105(d)(1): no more than
  /// 50% of a headwind and no less than 150% of a tailwind.
  final double headwindCredit = 0.5;
  final double tailwindPenalty = 1.5;

  /// Required distance may come within this fraction of the runway before
  /// it is flagged MARGINAL: the 115% all-engines factor of CS-25.113(a)(2)
  /// (and the same 15% wet-landing factor), since this model has no
  /// engine-failure / accelerate-stop or 35 ft screen allowance.
  final double marginalMarginFrac = 0.15;

  // Source: BA Concorde Flying Manual Vol II, "Operating Limitations"
  // 01.01.02 "Airplane General / Performance".
  final double minRunwayWidthFt = 150;
  final double maxCrosswindKt = 30;

  /// Maximum tailwind component for takeoff and landing -- 10 kt (BA
  /// Concorde Flying Manual, Operating Limitations).
  final double maxTailwindKt = 10;
  final double minAirfieldAltFt = -1000;
  final double maxAirfieldAltFt = 8000;
}
