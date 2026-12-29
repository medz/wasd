import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'canonical_trap.dart';
import 'model.dart';
import '../wasm/memory.dart' as wasm;
import 'current.dart';
import 'execution.dart';
import 'resource_table.dart';

/// Resolves an externally owned component handle to a waitable, when possible.
typedef WASIComponentWaitableResolver =
    WASIComponentWaitable? Function(int handle);

/// Component Model waitable event codes.
///
/// These integer values are the Canonical ABI event discriminants returned by
/// `waitable-set.wait` and `waitable-set.poll`.
enum WASIComponentWaitableEventCode {
  /// No event is currently available.
  none(0),

  /// A subtask state update is ready.
  subtask(1),

  /// A stream read copy completed or changed state.
  streamRead(2),

  /// A stream write copy completed or changed state.
  streamWrite(3),

  /// A future read copy completed or changed state.
  futureRead(4),

  /// A future write copy completed or changed state.
  futureWrite(5),

  /// The current task observed cancellation.
  taskCancelled(6);

  const WASIComponentWaitableEventCode(this.value);

  /// Canonical ABI integer discriminant.
  final int value;
}

/// A Canonical ABI waitable event tuple.
final class WASIComponentWaitableEvent {
  /// Creates an event with two canonical `u32` payload fields.
  const WASIComponentWaitableEvent({
    required this.code,
    this.payload1 = 0,
    this.payload2 = 0,
  });

  /// No event is currently ready.
  static const none = WASIComponentWaitableEvent(
    code: WASIComponentWaitableEventCode.none,
  );

  /// The current task observed cancellation.
  static const taskCancelled = WASIComponentWaitableEvent(
    code: WASIComponentWaitableEventCode.taskCancelled,
  );

  /// Event discriminant.
  final WASIComponentWaitableEventCode code;

  /// First canonical `u32` payload.
  final int payload1;

  /// Second canonical `u32` payload.
  final int payload2;

  /// Whether this event represents no ready work.
  bool get isNone => code == WASIComponentWaitableEventCode.none;

  /// Writes the two canonical `u32` payload fields to [memory].
  void writePayloadToMemory(wasm.Memory memory, int pointer) {
    final normalizedPointer = pointer.toUnsigned(32);
    if (normalizedPointer % 4 != 0) {
      throw StateError(
        'WASI component waitable event pointer must be aligned.',
      );
    }
    final memoryLength = memory.buffer.lengthInBytes;
    if (normalizedPointer > memoryLength ||
        8 > memoryLength - normalizedPointer) {
      throw RangeError.range(
        normalizedPointer + 8,
        0,
        memoryLength,
        'pointer + byte length',
      );
    }
    RangeError.checkValueInInterval(payload1, 0, _maxU32, 'payload1');
    RangeError.checkValueInInterval(payload2, 0, _maxU32, 'payload2');
    final data = ByteData.view(memory.buffer);
    data.setUint32(normalizedPointer, payload1, Endian.little);
    data.setUint32(normalizedPointer + 4, payload2, Endian.little);
  }
}

/// Task hook notified when a cancellable wait actually delivers cancellation.
abstract interface class WASIComponentCancellationDelivery {
  /// Marks the pending cancellation as delivered to the running task.
  void deliverCancellation();
}

/// Host-side representation of a Component Model waitable.
final class WASIComponentWaitable {
  /// Creates a waitable with a debug [name].
  WASIComponentWaitable(String name) : _name = name;

  final String _name;
  WASIComponentWaitableSet? _set;
  WASIComponentWaitableEvent Function()? _pendingEvent;
  Completer<void>? _pendingEventWaiter;
  bool _hasSyncWaiter = false;
  _WASIComponentWaitableCopyState _copyState =
      _WASIComponentWaitableCopyState.idle;

  /// Debug label used in diagnostics.
  String get name => _name;

  /// Whether an event is ready for delivery.
  bool get hasPendingEvent => _pendingEvent != null;

  /// Whether this waitable currently belongs to a waitable set.
  bool get inWaitableSet => _set != null;

  /// Whether a synchronous canonical operation is waiting on this waitable.
  bool get hasSyncWaiter => _hasSyncWaiter;

  /// Whether an async copy is active and waiting for event delivery.
  bool get hasActiveCopy =>
      _copyState == _WASIComponentWaitableCopyState.copying ||
      _copyState == _WASIComponentWaitableCopyState.cancellingCopy;

  /// Validates this waitable can be dropped.
  void requireDroppable() {
    if (hasActiveCopy) {
      throw StateError('WASI component waitable $name has an active copy.');
    }
    if (hasPendingEvent) {
      throw StateError('WASI component waitable $name has a pending event.');
    }
    if (_hasSyncWaiter) {
      throw StateError(
        'WASI component waitable $name has a synchronous waiter.',
      );
    }
  }

  /// Marks this waitable as owning an active async copy.
  void beginCopy() {
    if (_copyState != _WASIComponentWaitableCopyState.idle || hasPendingEvent) {
      throw StateError('WASI component waitable $name is not idle.');
    }
    _copyState = _WASIComponentWaitableCopyState.copying;
  }

  /// Applies the copy result when its pending event is delivered.
  void finishCopy({required bool dropped}) {
    if (!hasActiveCopy) {
      throw StateError('WASI component waitable $name has no active copy.');
    }
    _copyState = dropped
        ? _WASIComponentWaitableCopyState.done
        : _WASIComponentWaitableCopyState.idle;
  }

  /// Requests cancellation of the active async copy.
  ///
  /// Returns the pending event if cancellation can be delivered immediately, or
  /// null when an asynchronous caller must wait for the usual waitable event.
  WASIComponentWaitableEvent? cancelCopy({
    required bool asynchronous,
    required void Function() requestCancel,
    required void Function() cancel,
  }) {
    if (_copyState != _WASIComponentWaitableCopyState.copying ||
        _hasSyncWaiter) {
      throw StateError(
        'WASI component waitable $name has no cancellable active copy.',
      );
    }
    if (inWaitableSet && !asynchronous) {
      throw StateError('WASI component waitable $name is in a waitable set.');
    }
    if (!asynchronous && !hasPendingEvent) {
      throw UnsupportedError(
        'Synchronous WASI component copy cancellation waits are not supported.',
      );
    }
    _copyState = _WASIComponentWaitableCopyState.cancellingCopy;
    requestCancel();
    if (!hasPendingEvent) {
      cancel();
    }
    if (!hasPendingEvent) {
      if (asynchronous) {
        return null;
      }
      throw StateError('WASI component waitable $name has no cancel event.');
    }
    return takePendingEvent();
  }

  /// Requests cancellation and waits for the resulting copy event.
  Future<WASIComponentWaitableEvent> cancelCopyWhenReady({
    required void Function() requestCancel,
    required void Function() cancel,
  }) async {
    if (_copyState != _WASIComponentWaitableCopyState.copying ||
        _hasSyncWaiter) {
      throw StateError(
        'WASI component waitable $name has no cancellable active copy.',
      );
    }
    if (inWaitableSet) {
      throw StateError('WASI component waitable $name is in a waitable set.');
    }
    _copyState = _WASIComponentWaitableCopyState.cancellingCopy;
    requestCancel();
    if (!hasPendingEvent) {
      cancel();
    }
    if (hasPendingEvent) {
      return takePendingEvent();
    }
    return withSyncWaiter(waitForPendingEvent);
  }

  /// Sets the pending event delivered by the next wait or poll.
  void setPendingEvent(WASIComponentWaitableEvent Function() event) {
    _pendingEvent = event;
    final waiter = _pendingEventWaiter;
    if (waiter != null) {
      _pendingEventWaiter = null;
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
    _set?._completePendingWaiters();
  }

  /// Runs [callback] while this waitable is synchronously waited on.
  Future<T> withSyncWaiter<T>(Future<T> Function() callback) async {
    if (inWaitableSet) {
      throw StateError('WASI component waitable $name is in a waitable set.');
    }
    if (_hasSyncWaiter) {
      throw StateError(
        'WASI component waitable $name already has a synchronous waiter.',
      );
    }
    _hasSyncWaiter = true;
    try {
      return await callback();
    } finally {
      _hasSyncWaiter = false;
    }
  }

  /// Waits until this waitable has a pending event, then delivers it.
  Future<WASIComponentWaitableEvent> waitForPendingEvent() async {
    if (hasPendingEvent) {
      return takePendingEvent();
    }
    if (_pendingEventWaiter != null) {
      throw StateError(
        'WASI component waitable $name already has a pending event waiter.',
      );
    }
    final waiter = Completer<void>();
    _pendingEventWaiter = waiter;
    try {
      await WASIComponentGuestCall.suspend(waiter.future);
    } finally {
      if (identical(_pendingEventWaiter, waiter)) {
        _pendingEventWaiter = null;
      }
    }
    return takePendingEvent();
  }

  /// Delivers and clears the pending event.
  WASIComponentWaitableEvent takePendingEvent() {
    final event = _pendingEvent;
    if (event == null) {
      throw StateError('WASI component waitable $name has no pending event.');
    }
    _pendingEvent = null;
    return event();
  }

  /// Moves this waitable into [set], or removes it from any set when null.
  void join(WASIComponentWaitableSet? set) {
    if (_hasSyncWaiter) {
      throw ComponentTrap(
        'waitable cannot be used synchronously while added to a waitable set',
        'WASI component waitable $name has a synchronous waiter.',
      );
    }
    final currentSet = _set;
    if (identical(currentSet, set)) {
      return;
    }
    currentSet?._remove(this);
    _set = set;
    set?._add(this);
    if (hasPendingEvent) {
      set?._completePendingWaiters();
    }
  }

  /// Drops this waitable after validating it has no pending event or waiter.
  void drop() {
    requireDroppable();
    join(null);
  }

  /// Detaches this waitable during owning resource-scope cleanup.
  ///
  /// Explicit canonical drops must call [drop] so pending work still traps.
  void dispose() {
    final currentSet = _set;
    _set = null;
    currentSet?._remove(this);
  }
}

enum _WASIComponentWaitableCopyState { idle, copying, cancellingCopy, done }

/// A Component Model waitable set.
final class WASIComponentWaitableSet {
  /// Creates an empty waitable set with a debug [name].
  WASIComponentWaitableSet(String name) : _name = name;

  final String _name;
  final LinkedHashSet<WASIComponentWaitable> _waitables =
      LinkedHashSet<WASIComponentWaitable>.identity();
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  final _callbacks = <WASIComponentGuestCall>{};

  /// Debug label used in diagnostics.
  String get name => _name;

  /// Number of waitables in this set.
  int get length => _waitables.length;

  /// Whether this set contains no waitables.
  bool get isEmpty => _waitables.isEmpty;

  /// Whether any member has a pending event.
  bool get hasPendingEvent => _firstPendingWaitable() != null;

  /// Returns the next pending event, or [WASIComponentWaitableEvent.none].
  WASIComponentWaitableEvent poll() {
    final waitable = _firstPendingWaitable();
    if (waitable == null) {
      return WASIComponentWaitableEvent.none;
    }
    return waitable.takePendingEvent();
  }

  /// Waits until any member has a pending event.
  Future<WASIComponentWaitableEvent> wait() async {
    while (true) {
      final event = poll();
      if (!event.isNone) return event;
      final waiter = Completer<void>();
      _waiters.addLast(waiter);
      try {
        await WASIComponentGuestCall.suspend(waiter.future);
      } finally {
        _waiters.remove(waiter);
        _completePendingWaiters();
      }
    }
  }

  /// Waits for readiness or interruption, delivering only on the guest's turn.
  Future<WASIComponentWaitableEvent> waitUntil(
    Future<WASIComponentWaitableEvent> interrupt,
  ) async {
    while (true) {
      final event = poll();
      if (!event.isNone) return event;
      final waiter = Completer<void>();
      _waiters.addLast(waiter);
      try {
        final ready = await WASIComponentGuestCall.suspend(
          Future.any<WASIComponentWaitableEvent>([
            waiter.future.then((_) => WASIComponentWaitableEvent.none),
            interrupt,
          ]),
        );
        if (!ready.isNone) return ready;
      } finally {
        _waiters.remove(waiter);
        _completePendingWaiters();
      }
    }
  }

  /// Validates this set can be dropped.
  void requireDroppable() {
    if (_waitables.isNotEmpty) {
      throw StateError(
        'WASI component waitable set $name still contains waitables.',
      );
    }
    if (_waiters.isNotEmpty || _callbacks.isNotEmpty) {
      throw ComponentTrap(
        'cannot drop waitable set with waiters',
        'WASI component waitable set $name has active waiters.',
      );
    }
  }

  /// Detaches all members during owning resource-scope cleanup.
  ///
  /// Explicit canonical drops must call [requireDroppable] first.
  void dispose() {
    for (final waitable in _waitables.toList(growable: false)) {
      waitable.dispose();
    }
  }

  void _add(WASIComponentWaitable waitable) {
    _waitables.add(waitable);
  }

  void _remove(WASIComponentWaitable waitable) {
    _waitables.remove(waitable);
  }

  WASIComponentWaitable? _firstPendingWaitable() {
    for (final waitable in _waitables) {
      if (waitable.hasPendingEvent) {
        return waitable;
      }
    }
    return null;
  }

  void _completePendingWaiters() {
    for (final callback in _callbacks) {
      callback.notify();
    }
    if (_waiters.isNotEmpty && hasPendingEvent) {
      _waiters.removeFirst().complete();
    }
  }
}

/// Table-backed host for canonical waitable-set operations.
final class WASIComponentWaitableHost {
  /// Creates a waitable host backed by [table] or a new resource table.
  WASIComponentWaitableHost({
    WASIComponentResourceTable? table,
    Iterable<WASIComponentWaitableResolver> waitableResolvers = const [],
  }) : table = table ?? WASIComponentResourceTable(),
       _waitableResolvers = <WASIComponentWaitableResolver>[
         ...waitableResolvers,
       ] {
    _waitableType = this.table.defineType<WASIComponentWaitable>(
      'waitable',
      onDrop: (waitable) => waitable.dispose(),
    );
    _waitableSetType = this.table.defineType<WASIComponentWaitableSet>(
      'waitable-set',
      onDrop: (set) => set.dispose(),
    );
  }

  /// Resource table used for waitables and waitable sets.
  final WASIComponentResourceTable table;

  late final WASIComponentResourceType<WASIComponentWaitable> _waitableType;
  late final WASIComponentResourceType<WASIComponentWaitableSet>
  _waitableSetType;
  final List<WASIComponentWaitableResolver> _waitableResolvers;
  final WASIComponentCurrent<Object> _currentTask =
      WASIComponentCurrent<Object>();
  final Map<Object, _WASIComponentTaskCancellationState>
  _taskCancellationStates =
      Map<Object, _WASIComponentTaskCancellationState>.identity();
  final _WASIComponentTaskCancellationState _unscopedTaskCancellation =
      _WASIComponentTaskCancellationState();

  /// Whether a cancellable wait or poll can observe task cancellation.
  bool get hasPendingTaskCancellation =>
      _existingTaskCancellationState?.pending ?? false;

  /// Runs [callback] with task-local cancellation delivery for [task].
  T runWithTask<T>(Object task, T Function() callback) {
    return _currentTask.run(task, callback);
  }

  /// Runs [callback] with task-local cancellation delivery for [task] until it
  /// completes, then releases the task's cancellation state.
  Future<T> runWithTaskAsync<T>(
    Object task,
    Future<T> Function() callback,
  ) async {
    try {
      return await _currentTask.runAsync(task, callback);
    } finally {
      _taskCancellationStates.remove(task);
    }
  }

  /// Requests cancellation of the current component task.
  void requestTaskCancellation([Object? task]) {
    final state = _taskCancellationStateFor(task ?? _currentTask.current);
    state.pending = true;
    final waiter = state.waiter;
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete();
    }
  }

  /// Delivers pending cancellation to the current task once.
  bool deliverTaskCancellation() => _consumeTaskCancellation();

  /// Releases cancellation state retained for a resolved [task].
  void releaseTask(Object task) {
    _taskCancellationStates.remove(task);
  }

  /// Adds a resolver for waitables owned by another component host layer.
  void addWaitableResolver(WASIComponentWaitableResolver resolver) {
    _waitableResolvers.add(resolver);
  }

  /// Inserts a waitable and returns its component table handle.
  int insertWaitable(WASIComponentWaitable waitable) {
    return table.insert<WASIComponentWaitable>(_waitableType, waitable);
  }

  /// Creates a waitable handle with a debug [name].
  int createWaitable(String name) {
    return insertWaitable(WASIComponentWaitable(name));
  }

  /// Binds a decoded canonical waitable-set definition.
  WASIComponentCanonicalWaitableOperation bindCanonicalDefinition(
    WasmComponentCanonicalDefinition definition,
  ) {
    if (!_isWaitableCanonicalKind(definition.kind)) {
      throw UnsupportedError(
        'Wasm component canonical ${definition.kind.name} is not a waitable-set operation.',
      );
    }
    return WASIComponentCanonicalWaitableOperation._(
      kind: definition.kind,
      cancellable: definition.isCancellable,
      host: this,
    );
  }

  /// Binds all decoded canonical waitable-set definitions in [component].
  WASIComponentCanonicalWaitableProgram bindCanonicalDefinitions(
    WasmComponent component,
  ) {
    return WASIComponentCanonicalWaitableProgram(
      operations: List<WASIComponentCanonicalWaitableOperation>.unmodifiable([
        for (final definition in component.canonicalDefinitions)
          bindCanonicalDefinition(definition),
      ]),
    );
  }

  /// Executes `waitable-set.new`.
  int waitableSetNew() {
    return table.insert<WASIComponentWaitableSet>(
      _waitableSetType,
      WASIComponentWaitableSet('waitable-set'),
    );
  }

  /// Executes `waitable.join`.
  void waitableJoin(int waitable, int waitableSet) {
    final value = _waitableForHandle(waitable);
    if (value == null) {
      throw StateError('Unknown WASI component waitable handle: $waitable.');
    }
    void join(WASIComponentWaitableSet? set) {
      if (waitableSet == 0) {
        value.join(null);
        return;
      }
      value.join(set);
    }

    if (waitableSet == 0) {
      join(null);
    } else {
      table.borrow<WASIComponentWaitableSet, void>(
        _waitableSetType,
        waitableSet,
        join,
      );
    }
  }

  /// Executes `waitable-set.poll`.
  int waitableSetPollToMemory(
    int waitableSet,
    wasm.Memory memory,
    int pointer, {
    bool cancellable = false,
  }) {
    final event = table
        .borrow<WASIComponentWaitableSet, WASIComponentWaitableEvent>(
          _waitableSetType,
          waitableSet,
          (set) => _pollWaitableSet(set, cancellable: cancellable),
        );
    return _writeEventToMemory(event, memory, pointer);
  }

  /// Executes `waitable-set.wait`.
  Future<WASIComponentWaitableEvent> waitableSetWait(
    int waitableSet, {
    bool cancellable = false,
  }) {
    return table
        .borrowAsync<WASIComponentWaitableSet, WASIComponentWaitableEvent>(
          _waitableSetType,
          waitableSet,
          (set) => _waitForWaitableSet(set, cancellable: cancellable),
        );
  }

  /// Executes `waitable-set.wait` and writes its payload to memory.
  Future<int> waitableSetWaitToMemory(
    int waitableSet,
    wasm.Memory memory,
    int pointer, {
    bool cancellable = false,
  }) async {
    final event = await waitableSetWait(waitableSet, cancellable: cancellable);
    return _writeEventToMemory(event, memory, pointer);
  }

  /// Executes `waitable-set.drop`.
  void waitableSetDrop(int waitableSet) {
    final set = table.get<WASIComponentWaitableSet>(
      _waitableSetType,
      waitableSet,
    );
    set.requireDroppable();
    table.drop<WASIComponentWaitableSet>(_waitableSetType, waitableSet);
  }

  /// Drops a host-created waitable handle.
  void dropWaitable(int waitable) {
    final value = table.get<WASIComponentWaitable>(_waitableType, waitable);
    value.drop();
    table.drop<WASIComponentWaitable>(_waitableType, waitable);
  }

  int _writeEventToMemory(
    WASIComponentWaitableEvent event,
    wasm.Memory memory,
    int pointer,
  ) {
    event.writePayloadToMemory(memory, pointer);
    return event.code.value;
  }

  WASIComponentWaitableEvent _pollWaitableSet(
    WASIComponentWaitableSet set, {
    required bool cancellable,
  }) {
    if (cancellable && deliverTaskCancellation()) {
      return WASIComponentWaitableEvent.taskCancelled;
    }
    return set.poll();
  }

  Future<WASIComponentWaitableEvent> _waitForWaitableSet(
    WASIComponentWaitableSet set, {
    required bool cancellable,
  }) {
    final immediate = _pollWaitableSet(set, cancellable: cancellable);
    if (!immediate.isNone) {
      return Future<WASIComponentWaitableEvent>.value(immediate);
    }
    if (!cancellable) {
      return set.wait();
    }
    final cancellationState = _taskCancellationState;
    if (cancellationState.waiter != null) {
      throw StateError(
        'WASI component task cancellation already has a cancellable waiter.',
      );
    }

    final waiter = Completer<void>();
    cancellationState.waiter = waiter;
    return set
        .waitUntil(
          waiter.future.then<WASIComponentWaitableEvent>(
            (_) => WASIComponentWaitableEvent.taskCancelled,
          ),
        )
        .then((event) {
          if (event.code == WASIComponentWaitableEventCode.taskCancelled) {
            _consumeTaskCancellation();
          }
          return event;
        })
        .whenComplete(() {
          if (identical(cancellationState.waiter, waiter)) {
            cancellationState.waiter = null;
          }
        });
  }

  bool _consumeTaskCancellation() {
    final state = _existingTaskCancellationState;
    if (state == null || !state.pending) {
      return false;
    }
    final task = _currentTask.current;
    if (task is WASIComponentCancellationDelivery) {
      task.deliverCancellation();
    }
    state.pending = false;
    return true;
  }

  _WASIComponentTaskCancellationState? get _existingTaskCancellationState {
    final task = _currentTask.current;
    return task == null
        ? _unscopedTaskCancellation
        : _taskCancellationStates[task];
  }

  _WASIComponentTaskCancellationState get _taskCancellationState =>
      _taskCancellationStateFor(_currentTask.current);

  _WASIComponentTaskCancellationState _taskCancellationStateFor(Object? task) {
    if (task == null) {
      return _unscopedTaskCancellation;
    }
    return _taskCancellationStates.putIfAbsent(
      task,
      _WASIComponentTaskCancellationState.new,
    );
  }

  WASIComponentWaitable? _waitableForHandle(int handle) {
    if (table.containsType<WASIComponentWaitable>(_waitableType, handle)) {
      return table.get<WASIComponentWaitable>(_waitableType, handle);
    }
    for (final resolver in _waitableResolvers) {
      final waitable = resolver(handle);
      if (waitable != null) {
        return waitable;
      }
    }
    return null;
  }
}

final class _WASIComponentTaskCancellationState {
  bool pending = false;
  Completer<void>? waiter;
}

/// Executable waitable-set canonical program for a decoded component.
final class WASIComponentCanonicalWaitableProgram {
  /// Creates a canonical waitable program from ordered [operations].
  const WASIComponentCanonicalWaitableProgram({required this.operations});

  /// Waitable operations in component canonical definition order.
  final List<WASIComponentCanonicalWaitableOperation> operations;

  /// Invokes a non-memory waitable operation.
  Object? invoke(int canonicalIndex, List<Object?> args) {
    final operation = _operationAt(canonicalIndex);
    switch (operation.kind) {
      case WasmComponentCanonicalKind.waitableSetNew:
        _expectArity(canonicalIndex, args, 0);
        return operation.waitableSetNew();
      case WasmComponentCanonicalKind.waitableSetDrop:
        _expectArity(canonicalIndex, args, 1);
        operation.waitableSetDrop(_expectHandle(canonicalIndex, args[0]));
        return null;
      case WasmComponentCanonicalKind.waitableJoin:
        _expectArity(canonicalIndex, args, 2);
        operation.waitableJoin(
          _expectHandle(canonicalIndex, args[0]),
          _expectNonNegativeInt(canonicalIndex, args[1], 'waitableSet'),
        );
        return null;
      default:
        throw StateError(
          'WASI component canonical ${operation.kind.name} requires memory invocation.',
        );
    }
  }

  /// Invokes a waitable operation that writes an event payload to memory.
  Object? invokeWithMemory(
    int canonicalIndex,
    wasm.Memory memory,
    List<Object?> args,
  ) {
    final operation = _operationAt(canonicalIndex);
    switch (operation.kind) {
      case WasmComponentCanonicalKind.waitableSetPoll:
        _expectArity(canonicalIndex, args, 2);
        return operation.waitableSetPollToMemory(
          _expectHandle(canonicalIndex, args[0]),
          memory,
          _expectPointer(canonicalIndex, args[1]),
        );
      default:
        return invoke(canonicalIndex, args);
    }
  }

  /// Invokes a waitable operation and waits for an event when required.
  Future<Object?> invokeWithMemoryAsync(
    int canonicalIndex,
    wasm.Memory memory,
    List<Object?> args,
  ) async {
    final operation = _operationAt(canonicalIndex);
    switch (operation.kind) {
      case WasmComponentCanonicalKind.waitableSetWait:
        _expectArity(canonicalIndex, args, 2);
        return operation.waitableSetWaitToMemory(
          _expectHandle(canonicalIndex, args[0]),
          memory,
          _expectPointer(canonicalIndex, args[1]),
        );
      default:
        return invokeWithMemory(canonicalIndex, memory, args);
    }
  }

  WASIComponentCanonicalWaitableOperation _operationAt(int canonicalIndex) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown WASI component canonical waitable index: $canonicalIndex.',
      );
    }
    return operations[canonicalIndex];
  }
}

/// Executable form of a canonical waitable-set operation.
final class WASIComponentCanonicalWaitableOperation {
  const WASIComponentCanonicalWaitableOperation._({
    required this.kind,
    required this.cancellable,
    required WASIComponentWaitableHost host,
  }) : _host = host;

  /// Canonical waitable-set operation kind.
  final WasmComponentCanonicalKind kind;

  /// Whether this wait or poll definition was decoded with cancellability.
  final bool cancellable;

  final WASIComponentWaitableHost _host;

  /// Executes `waitable-set.new`.
  int waitableSetNew() {
    _requireKind(WasmComponentCanonicalKind.waitableSetNew);
    return _host.waitableSetNew();
  }

  /// Executes `waitable-set.poll`.
  int waitableSetPollToMemory(
    int waitableSet,
    wasm.Memory memory,
    int pointer,
  ) {
    _requireKind(WasmComponentCanonicalKind.waitableSetPoll);
    return _host.waitableSetPollToMemory(
      waitableSet,
      memory,
      pointer,
      cancellable: cancellable,
    );
  }

  /// Executes `waitable-set.wait`.
  Future<int> waitableSetWaitToMemory(
    int waitableSet,
    wasm.Memory memory,
    int pointer,
  ) {
    _requireKind(WasmComponentCanonicalKind.waitableSetWait);
    return _host.waitableSetWaitToMemory(
      waitableSet,
      memory,
      pointer,
      cancellable: cancellable,
    );
  }

  /// Executes `waitable-set.drop`.
  void waitableSetDrop(int waitableSet) {
    _requireKind(WasmComponentCanonicalKind.waitableSetDrop);
    _host.waitableSetDrop(waitableSet);
  }

  /// Executes `waitable.join`.
  void waitableJoin(int waitable, int waitableSet) {
    _requireKind(WasmComponentCanonicalKind.waitableJoin);
    _host.waitableJoin(waitable, waitableSet);
  }

  void _requireKind(WasmComponentCanonicalKind expected) {
    if (kind != expected) {
      throw StateError(
        'WASI component canonical ${kind.name} cannot execute ${expected.name}.',
      );
    }
  }
}

bool _isWaitableCanonicalKind(WasmComponentCanonicalKind kind) {
  return kind == WasmComponentCanonicalKind.waitableSetNew ||
      kind == WasmComponentCanonicalKind.waitableSetWait ||
      kind == WasmComponentCanonicalKind.waitableSetPoll ||
      kind == WasmComponentCanonicalKind.waitableSetDrop ||
      kind == WasmComponentCanonicalKind.waitableJoin;
}

void _expectArity(int canonicalIndex, List<Object?> args, int expected) {
  if (args.length != expected) {
    throw StateError(
      'WASI component canonical waitable index $canonicalIndex expected '
      '$expected arguments, got ${args.length}.',
    );
  }
}

int _expectHandle(int canonicalIndex, Object? value) {
  return _expectNonNegativeInt(canonicalIndex, value, 'handle');
}

int _expectNonNegativeInt(int canonicalIndex, Object? value, String name) {
  if (value is! int || value < 0) {
    throw StateError(
      'WASI component canonical waitable index $canonicalIndex expected '
      '$name to be a non-negative int.',
    );
  }
  return value;
}

int _expectPointer(int canonicalIndex, Object? value) {
  if (value is int) {
    return value.toUnsigned(32);
  }
  throw StateError(
    'WASI component canonical waitable index $canonicalIndex expected pointer.',
  );
}

const int _maxU32 = 0xffffffff;

/// Runtime copy status evaluated when a pending event is delivered.
extension WASIComponentCanonicalWaitableCopyState on WASIComponentWaitable {
  /// Whether cancellation must take precedence when a pending event is delivered.
  bool get isCopyCancellationRequested =>
      _copyState == _WASIComponentWaitableCopyState.cancellingCopy;
}

/// Runtime delivery always polls in the resumed guest's turn.
extension ComponentCallbackWait on WASIComponentWaitableHost {
  /// Parks a callback until its exclusive lock and an event are available.
  Future<WASIComponentWaitableEvent> callbackEvent(
    WASIComponentGuestCall call,
    int? handle,
    bool Function() cancelled,
  ) async {
    final set = handle == null ? null : table.get(_waitableSetType, handle);
    if (!deliverTaskCancellation()) {
      set?._callbacks.add(call);
      try {
        await call.parkCallback(
          () => cancelled() || set == null || set.hasPendingEvent,
        );
      } finally {
        set?._callbacks.remove(call);
      }
      if (!deliverTaskCancellation()) {
        return set?.poll() ?? WASIComponentWaitableEvent.none;
      }
    }
    return WASIComponentWaitableEvent.taskCancelled;
  }
}
