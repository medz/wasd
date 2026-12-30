import '../../component/wit_adapter.dart';
import '../../host/clocks.dart';
import '../component/clocks.dart';
import '../component/values.dart' as wit;

/// WASI 0.3 clock readings and asynchronous waits.
final class WASIPreview3ClocksHost {
  final _clock = HostClocks();

  /// Standard clock callbacks.
  late final Map<String, WitAdapterCallback> imports = Map.unmodifiable({
    'wasi:clocks/monotonic-clock@0.3.0.now': (_) => _clock.now,
    'wasi:clocks/monotonic-clock@0.3.0.get-resolution': (_) =>
        HostClocks.resolution,
    'wasi:clocks/monotonic-clock@0.3.0.wait-until': (args) {
      final deadline = _clock.at(wit.u64(args.single));
      return deadline.isReady ? null : deadline.wait();
    },
    'wasi:clocks/monotonic-clock@0.3.0.wait-for': (args) =>
        _clock.after(wit.u64(args.single)).wait(),
    'wasi:clocks/system-clock@0.3.0.now': (_) => systemTime(),
    'wasi:clocks/system-clock@0.3.0.get-resolution': (_) =>
        HostClocks.resolution,
  });
}
