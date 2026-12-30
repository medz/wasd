import '../../component/wit_adapter.dart';
import '../../host/clocks.dart';
import '../component/clocks.dart';
import '../component/values.dart' as wit;
import 'poll.dart';

/// WASI 0.2 clock subscriptions.
final class WASIPreview2ClocksHost {
  /// Creates a clocks host whose subscriptions are owned by [pollHost].
  WASIPreview2ClocksHost({WASIPreview2PollHost? pollHost})
    : pollHost = pollHost ?? WASIPreview2PollHost();

  /// Poll host used for instant and duration handles.
  final WASIPreview2PollHost pollHost;
  final _clock = HostClocks();

  /// Standard clock callbacks.
  late final Map<String, WitAdapterCallback> imports = Map.unmodifiable({
    'wasi:clocks/monotonic-clock@0.2.0.now': (_) => _clock.now,
    'wasi:clocks/monotonic-clock@0.2.0.resolution': (_) =>
        HostClocks.resolution,
    'wasi:clocks/monotonic-clock@0.2.0.subscribe-instant': (args) =>
        pollHost.insertDeadline(_clock.at(wit.u64(args.single))),
    'wasi:clocks/monotonic-clock@0.2.0.subscribe-duration': (args) =>
        pollHost.insertDeadline(_clock.after(wit.u64(args.single))),
    'wasi:clocks/wall-clock@0.2.0.now': (_) => systemTime(),
    'wasi:clocks/wall-clock@0.2.0.resolution': (_) => wit.record([
      wit.integerData(BigInt.zero),
      wit.integerData(HostClocks.nanosPerMicrosecond),
    ]),
  });
}
