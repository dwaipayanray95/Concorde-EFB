import 'package:concorde_efb/features/logbook/presentation/logbook_providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime.utc(2026, 11, 30, 16, 40);
  test('first in-flight checkpoint is due immediately', () {
    expect(FlightTrackerNotifier.checkpointDue(null, t0), isTrue);
  });
  test('checkpoints are spaced by checkpointEvery', () {
    const every = FlightTrackerNotifier.checkpointEvery;
    expect(
      FlightTrackerNotifier.checkpointDue(
        t0,
        t0.add(every - const Duration(seconds: 1)),
      ),
      isFalse,
    );
    expect(FlightTrackerNotifier.checkpointDue(t0, t0.add(every)), isTrue);
  });
}
