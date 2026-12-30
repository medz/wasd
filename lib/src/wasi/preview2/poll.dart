import 'dart:async';

import '../../component/model.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/clocks.dart';
import '../component/values.dart' as wit;

/// Readiness source for WASI 0.2 `wasi:io/poll.pollable`.
final class WASIPreview2Pollable {
  /// Creates a pollable backed by readiness and wait callbacks.
  WASIPreview2Pollable({
    required bool Function() isReady,
    required Future<void> Function() waitReady,
  }) : _isReady = isReady,
       _waitReady = waitReady,
       _deadline = null;

  WASIPreview2Pollable._clock(HostDeadline deadline)
    : _isReady = (() => deadline.isReady),
      _waitReady = deadline.wait,
      _deadline = deadline;

  final HostDeadline? _deadline;
  late final _polls = <Completer<void>>{};
  bool _watching = false;

  // Subscribe once to a pending I/O source. Losing polls detach their
  // completers immediately, even if the source never becomes ready.
  void _watch(Completer<void> poll) {
    _polls.add(poll);
    if (_watching) return;
    _watching = true;
    Future.sync(_waitReady).then((_) => _wake(), onError: _wake);
  }

  void _wake([Object? error, StackTrace? stack]) {
    _watching = false;
    for (final poll in _polls) {
      if (poll.isCompleted) continue;
      if (error == null) {
        poll.complete();
      } else {
        poll.completeError(error, stack);
      }
    }
    _polls.clear();
  }

  final bool Function() _isReady;
  final Future<void> Function() _waitReady;

  /// Whether this pollable can complete without blocking.
  bool get isReady => _isReady();

  /// Waits until this pollable becomes ready.
  Future<void> block() async {
    while (!_isReady()) {
      await _waitReady();
    }
  }
}

/// WASI 0.2 `wasi:io/poll` host imports.
final class WASIPreview2PollHost {
  /// Creates a poll host backed by [table] or a new component resource table.
  WASIPreview2PollHost({ComponentResourceTable? table})
    : table = table ?? ComponentResourceTable();

  /// Component resource table that owns `pollable` handles.
  final ComponentResourceTable table;

  late final ComponentResourceType<WASIPreview2Pollable> _pollableType = table
      .defineType<WASIPreview2Pollable>('wasi:io/poll@0.2.0.pollable');

  /// Standard `wasi:io/poll@0.2.0` import callbacks.
  late final Map<String, WitAdapterCallback> imports =
      Map<String, WitAdapterCallback>.unmodifiable({
        'wasi:io/poll@0.2.0.pollable.ready': (args) =>
            _ready(wit.handle(args.single)),
        'wasi:io/poll@0.2.0.pollable.block': (args) =>
            _block(wit.handle(args.single)),
        'wasi:io/poll@0.2.0.poll': (args) => _poll(args.single),
      });

  /// Inserts [pollable] and returns an owned component handle.
  int insert(WASIPreview2Pollable pollable) {
    return table.insert<WASIPreview2Pollable>(_pollableType, pollable);
  }

  bool _ready(int handle) {
    return table.borrow<WASIPreview2Pollable, bool>(
      _pollableType,
      handle,
      (pollable) => pollable.isReady,
    );
  }

  FutureOr<void> _block(int handle) {
    final pollable = table.get<WASIPreview2Pollable>(_pollableType, handle);
    if (pollable.isReady) {
      return null;
    }
    return pollable.block();
  }

  FutureOr<ComponentValueData> _poll(Object? value) {
    final sources = [
      for (final item in wit.listData(value).items)
        table.get(_pollableType, wit.handle(item)),
    ];
    if (sources.isEmpty) {
      throw StateError('WASI poll requires at least one pollable.');
    }
    final ready = _readyIndexes(sources);
    return ready ?? _pollAsync(sources);
  }

  Future<ComponentValueData> _pollAsync(
    List<WASIPreview2Pollable> sources,
  ) async {
    final unique = sources.toSet();
    while (true) {
      final wake = Completer<void>();
      Duration? next;
      for (final source in unique) {
        final deadline = source._deadline;
        if (deadline == null) {
          source._watch(wake);
        } else {
          final delay = deadline.nextDelay;
          if (next == null || delay < next) next = delay;
        }
      }
      final timer = next == null
          ? null
          : Timer(next, () {
              if (!wake.isCompleted) wake.complete();
            });
      try {
        await wake.future;
      } finally {
        timer?.cancel();
        for (final source in unique) {
          if (source._deadline == null) source._polls.remove(wake);
        }
      }
      final ready = _readyIndexes(sources);
      if (ready != null) return ready;
    }
  }

  ComponentValueData? _readyIndexes(List<WASIPreview2Pollable> sources) {
    final ready = [
      for (var i = 0; i < sources.length; i++)
        if (sources[i].isReady) wit.integerData(i),
    ];
    return ready.isEmpty ? null : wit.list(ready);
  }
}

/// Internal canonical ABI access to this host's resource identities.
extension WASIPreview2PollResourceTypes on WASIPreview2PollHost {
  /// Registers the deadline without starting a timer until a guest waits.
  int insertDeadline(HostDeadline deadline) =>
      insert(WASIPreview2Pollable._clock(deadline));

  /// Returns the actual nominal type owned by this host.
  ComponentResourceType<Object>? canonicalResourceType(String resourceName) =>
      switch (resourceName) {
        'pollable' => _pollableType,
        _ => null,
      };
}
