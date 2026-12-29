part of 'async_host.dart';

// A canonical buffer remains guest-owned until its progress event is taken.
// A unit copy only needs the count, even for a very large stream.
final class _Buffer {
  _Buffer(this.length, {this.source, this.target});
  final int length;
  final WASIComponentAsyncCopySource<Object?>? source;
  final WASIComponentAsyncCopyTarget<Object?>? target;
  int progress = 0;
  int get remaining => length - progress;

  void transferTo(_Buffer dest) {
    final count = remaining < dest.remaining ? remaining : dest.remaining;
    final src = source;
    final dst = dest.target;
    if (src != null && dst != null) {
      if (src.checkSameOwner &&
          src.owner != null &&
          identical(src.owner, dst.owner)) {
        throw ComponentTrap(
          'cannot read from and write to intra-component future/stream with non-numeric payload',
        );
      }
      dst.writePrefix(src.readPrefix(count));
    } else if (dst != null) {
      dst.writePrefix(List<Object?>.filled(count, null));
    }
    progress += count;
    dest.progress += count;
  }
}

enum _EndState { idle, copying, cancelling, done }

/// Guest-owned ends rendezvous synchronously. Host-created queues and producers
/// retain their own buffering, readiness and cancellation policies.
final class _GuestEnd implements ComponentGuestInput<Object?> {
  _GuestEnd(this.reader, this.future);

  static final of = Expando<_GuestEnd>();

  static void connect(Object read, Object write, {required bool future}) {
    final src = of[read] = _GuestEnd(true, future);
    final dst = of[write] = _GuestEnd(false, future);
    src.other = dst;
    dst.other = src;
    attachComponentInput<Object?>(read, src);
  }

  final bool reader;
  final bool future;
  _GuestEnd? other;
  _Buffer? buffer;
  _EndState state = _EndState.idle;
  WASIComponentWaitable? _waitable;
  int _handle = 0;
  void Function()? _release;

  String get name => future ? 'future' : 'stream';
  bool get busy => state == _EndState.copying || state == _EndState.cancelling;
  String get opposite => reader ? 'writable' : 'readable';

  void bind(int handle, WASIComponentWaitable waitable) {
    _handle = handle;
    _waitable = waitable;
    if (closed && state != _EndState.done) _notify(0);
  }

  void unbind() {
    _waitable?.dispose();
    _waitable = null;
    _handle = 0;
  }

  void requireIdle(String operation) {
    if (busy) throw ComponentTrap('cannot $operation busy $name');
    if (state == _EndState.done) {
      if (future && reader) {
        throw ComponentTrap(
          'cannot $operation future after previous read succeeded',
        );
      }
      throw ComponentTrap(
        'cannot $operation $name after being notified that the $opposite end dropped',
      );
    }
    if (_waitable?.inWaitableSet ?? false) {
      throw ComponentTrap(
        "cannot $operation $name while it's in a waitable set",
      );
    }
  }

  void forward(_GuestEnd dst) {
    requireIdle('forward');
    dst.requireIdle('forward');
    final write = other;
    final read = dst.other;
    if (write == dst || write == null || read == null) {
      drop();
      dst.drop();
      return;
    }
    other = dst.other = null;
    write.other = read;
    read.other = write;
    final r = read.buffer;
    final w = write.buffer;
    if (r != null && w != null) {
      final smaller = r.remaining > w.remaining ? write : read;
      final pending = smaller.buffer!;
      smaller.buffer = null;
      smaller._copy(pending);
    }
  }

  void requireDroppable() {
    if (busy) {
      throw ComponentTrap(
        reader ? 'cannot remove busy $name' : 'cannot drop busy $name',
      );
    }
    if (future && !reader && state != _EndState.done) {
      throw ComponentTrap(
        'cannot drop future write end without first writing a value',
      );
    }
  }

  @override
  void drop() {
    final peer = other;
    if (peer != null) {
      other = peer.other = null;
      if (peer._waitable?.hasPendingEvent ?? false) {
        peer._clear();
      } else if (peer.state != _EndState.done) {
        peer._notify(0);
      }
    }
    if (_handle == 0 && busy) _notify(0);
    _clear();
    unbind();
  }

  void _clear() {
    buffer = null;
    _releaseScope();
  }

  void _releaseScope() {
    final release = _release;
    _release = null;
    release?.call();
  }

  void _checkSync(bool asynchronous) {
    if (!asynchronous && _waitable!.inWaitableSet) {
      throw ComponentTrap(
        'waitable cannot be used synchronously while added to a waitable set',
      );
    }
  }

  int cancel(bool asynchronous) {
    _checkSync(asynchronous);
    final waitable = _waitable!;
    if (state != _EndState.copying || waitable.hasSyncWaiter) {
      throw ComponentTrap(
        'cannot have concurrent operations active on a future/stream',
      );
    }
    state = _EndState.cancelling;
    if (!waitable.hasPendingEvent) _notify(0);
    return waitable.takePendingEvent().payload2;
  }

  FutureOr<int> start(
    _Buffer data,
    bool asynchronous,
    WASIComponentResourceTable table,
  ) {
    _checkSync(asynchronous);
    if (busy) {
      throw ComponentTrap(
        'cannot have concurrent operations active on a future/stream',
      );
    }
    if (state == _EndState.done) {
      if (future) {
        throw ComponentTrap(
          reader
              ? 'cannot read from future after previous read succeeded'
              : 'cannot write to future after previous write succeeded or readable end dropped',
        );
      }
      final action = reader ? 'read from' : 'write to';
      throw ComponentTrap(
        'cannot $action stream after being notified that the $opposite end dropped',
      );
    }
    final waitable = _waitable!;
    _copy(data);
    if (waitable.hasPendingEvent) return waitable.takePendingEvent().payload2;
    final execution = WASIComponentGuestCall.current;
    if (execution != null) {
      final lease = table.retainCanonicalScope();
      final unregister = execution.store.retainPendingCopy(() async {
        if (busy) drop();
      });
      _release = () {
        unregister();
        lease?.release();
      };
    }
    if (asynchronous) return wasiComponentAsyncBlocked;
    return waitable
        .withSyncWaiter(waitable.waitForPendingEvent)
        .then((event) => event.payload2);
  }

  void _copy(_Buffer data) {
    state = _EndState.copying;
    final peer = other;
    if (peer == null) return;
    final pending = peer.buffer;
    if (pending == null) {
      buffer = data;
    } else if (data.remaining > 0 && pending.remaining > 0) {
      if (reader) {
        pending.transferTo(data);
      } else {
        data.transferTo(pending);
      }
      if (pending.remaining == 0) peer.buffer = null;
      _notify(data.progress);
      peer._notify(pending.progress);
    } else if (data.remaining > 0 || (reader && pending.remaining == 0)) {
      peer.buffer = null;
      buffer = data;
      peer._notify(0);
    } else {
      _notify(0);
    }
  }

  void _notify(int progress) {
    _waitable?.setPendingEvent(() {
      // Observe drop and cancellation at delivery. A waiting partial buffer
      // can accept more prefixes before its owner takes this event.
      final status = future && progress == 1
          ? WASIComponentAsyncCopyStatus.completed
          : closed
          ? WASIComponentAsyncCopyStatus.dropped
          : state == _EndState.cancelling
          ? WASIComponentAsyncCopyStatus.cancelled
          : WASIComponentAsyncCopyStatus.completed;
      state = closed || (future && progress == 1)
          ? _EndState.done
          : _EndState.idle;
      final event = WASIComponentWaitableEvent(
        code: future
            ? reader
                  ? WASIComponentWaitableEventCode.futureRead
                  : WASIComponentWaitableEventCode.futureWrite
            : reader
            ? WASIComponentWaitableEventCode.streamRead
            : WASIComponentWaitableEventCode.streamWrite,
        payload1: _handle,
        payload2: (future ? 0 : progress << 4) | status.code,
      );
      _clear();
      return event;
    });
    // A full transfer no longer references guest memory. Keep a partial
    // buffer pinned until delivery, cancellation or the peer closes.
    if (buffer == null || closed) _releaseScope();
  }

  @override
  bool get available => (other?.buffer?.remaining ?? 0) > 0;

  @override
  bool get closed => other == null;

  _Buffer _hostBuffer(int count, List<Object?> values) {
    RangeError.checkNotNegative(count, 'count');
    requireIdle('read');
    if (_waitable != null) throw StateError('Readable is owned by a guest.');
    bind(0, WASIComponentWaitable('host $name'));
    return _Buffer(
      count,
      target: WASIComponentAsyncCopyTarget<Object?>(
        length: count,
        writePrefix: values.addAll,
      ),
    );
  }

  @override
  List<Object?> readNow(int count) {
    if (!future && closed) return const [];
    if (!available && !closed) {
      if (future) throw StateError('Future is not ready.');
      return const [];
    }
    final values = <Object?>[];
    final target = _hostBuffer(count, values);
    try {
      _copy(target);
      _waitable!.takePendingEvent();
      return values;
    } finally {
      unbind();
    }
  }

  @override
  Future<List<Object?>> readLater(int count) async {
    if (!future && closed) return const [];
    final values = <Object?>[];
    final target = _hostBuffer(count, values);
    final waitable = _waitable!;
    try {
      _copy(target);
      await waitable.waitForPendingEvent();
      return values;
    } finally {
      unbind();
    }
  }
}

extension on WASIComponentCanonicalAsyncOperation {
  ({FutureOr<Object?> result})? _guestOperation(
    List<Object?> args,
    wasm.Memory? memory,
    WASIComponentCanonicalRealloc? realloc,
  ) {
    final type = _valueType;
    if (type == null || type.canonicalOwner == null) return null;
    if (kind == WasmComponentCanonicalKind.streamNew) {
      return (result: type.streamNewHandles(guest: true).packed);
    }
    if (kind == WasmComponentCanonicalKind.futureNew) {
      return (result: type.futureNewHandles(guest: true).packed);
    }
    final table = type.table;
    final handle = args.first as int;
    final end = _GuestEnd.of[table.canonicalValueOf(handle)];
    if (end == null) return null;
    final future = end.future;
    void check(int index, bool read) {
      final expected = future
          ? read
                ? type.readableFutureType
                : type.writableFutureType
          : read
          ? type.readableStreamType
          : type.writableStreamType;
      if (expected == null || !table.containsType(expected, index)) {
        throw WASIComponentResourceTrap.wrongEndpoint(
          type.guestIndex!(index),
          type.name,
        );
      }
    }

    check(handle, end.reader);
    switch (kind) {
      case WasmComponentCanonicalKind.streamForward:
      case WasmComponentCanonicalKind.futureForward:
        final dst = args.last as int;
        check(dst, false);
        end.forward(_GuestEnd.of[table.canonicalValueOf(dst)]!);
        for (final index in [handle, dst]) {
          table.take(table.canonicalTypeOf(index), index);
          type.endpointWaitables.dropHandle(index);
        }
        return (result: null);
      case WasmComponentCanonicalKind.streamDropReadable:
      case WasmComponentCanonicalKind.streamDropWritable:
      case WasmComponentCanonicalKind.futureDropReadable:
      case WasmComponentCanonicalKind.futureDropWritable:
        end.requireDroppable();
        table.drop(table.canonicalTypeOf(handle), handle);
        return (result: null);
      case WasmComponentCanonicalKind.streamCancelRead:
      case WasmComponentCanonicalKind.streamCancelWrite:
      case WasmComponentCanonicalKind.futureCancelRead:
      case WasmComponentCanonicalKind.futureCancelWrite:
        return (result: end.cancel(isAsync));
      case WasmComponentCanonicalKind.streamRead:
      case WasmComponentCanonicalKind.streamWrite:
      case WasmComponentCanonicalKind.futureRead:
      case WasmComponentCanonicalKind.futureWrite:
        final pointer = args[1] as int;
        final count = future ? 1 : args[2] as int;
        _checkCopyElementCount(count);
        final _Buffer buffer;
        if (type.valueValidator.kind == _WASIComponentAsyncValueShape.unit) {
          buffer = _Buffer(count);
        } else if (end.reader) {
          _requireReallocForReadToMemory(
            type.valueValidator,
            type.name,
            realloc,
            count,
          );
          _checkReadToMemoryRange(
            type.valueValidator,
            type.name,
            memory!,
            pointer,
            count,
          );
          buffer = _Buffer(
            count,
            target: type._copyTarget(
              memory,
              pointer,
              count,
              stringEncoding,
              realloc,
            ),
          );
        } else {
          buffer = _Buffer(
            count,
            source: type._copySource(memory!, pointer, count, stringEncoding),
          );
        }
        return (result: end.start(buffer, isAsync, table));
      default:
        return null;
    }
  }
}
