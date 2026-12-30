import '../../component/model.dart';
import '../../host/clocks.dart';
import 'values.dart' as wit;

/// The 0.2 wall clock and 0.3 system clock both use a seconds/nanos record.
ComponentValueData systemTime() {
  final micros = HostClocks.epochMicros;
  final fraction = micros % Duration.microsecondsPerSecond;
  final seconds = (micros - fraction) ~/ Duration.microsecondsPerSecond;
  return wit.record([
    wit.integerData(BigInt.from(seconds)),
    wit.integerData(fraction * HostClocks.nanosPerMicrosecond),
  ]);
}
