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
typedef ComponentWaitableResolver = ComponentWaitable? Function(int handle);

/// Component Model waitable event codes.
///
/// These integer values are the Canonical ABI event discriminants returned by
/// `waitable-set.wait` and `waitable-set.poll`.
enum ComponentWaitableEventCode {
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

  const ComponentWaitableEventCode(this.value);

  /// Canonical ABI integer discriminant.
  final int value;
}

/// A Canonical ABI waitable event tuple.
final class ComponentWaitableEvent {
  /// Creates an event with two canonical `u32` payload fields.
  const ComponentWaitableEvent({
    required this.code,
    this.payload1 = 0,
    this.payload2 = 0,
  });

  /// No event is currently ready.
  static const none = ComponentWaitableEvent(
    code: ComponentWaitableEventCode.none,
  );

  /// The current task observed cancellation.
  static const taskCancelled = ComponentWaitableEvent(
    code: ComponentWaitableEventCode.taskCancelled,
  );

  /// Event discriminant.
  final ComponentWaitableEventCode code;

  /// First canonical `u32` payload.
  final int payload1;

  /// Second canonical `u32` payload.
  final int payload2;

  /// Whether this event represents no ready work.
  bool get isNone => code == ComponentWaitableEventCode.none;

  /// Writes the two canonical `u32` payload fields to [memory].
  void writePayloadToMemory(wasm.Memory memory, int pointer) {
    final normalizedPointer = pointer.toUnsigned(32);
    if (normalizedPointer % 4 != 0) {
      throw StateError('Component waitable event pointer must be aligned.');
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
abstract interface class ComponentCancellationDelivery {
  /// Marks the pending cancellation as delivered to the running task.
  void deliverCancellation();
}

/// Host-side representation of a Component Model waitable.
final class ComponentWaitable {
  /// Creates a waitable with a debug [name].
  ComponentWaitable(String name) : _name = name;

  final String _name;
  ComponentWaitableSet? _set;
  ComponentWaitableEvent Function()? _pendingEvent;
  Completer<void>? _pendingEventWaiter;
  bool _hasSyncWaiter = false;
  _ComponentWaitableCopyState _copyState = _ComponentWaitableCopyState.idle;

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
      _copyState == _ComponentWaitableCopyState.copying ||
      _copyState == _ComponentWaitableCopyState.cancellingCopy;

  /// Validates this waitable can be dropped.
  void requireDroppable() {
    if (hasActiveCopy) {
      throw StateError('Component waitable $name has an active copy.');
    }
    if (hasPendingEvent) {
      throw StateError('Component waitable $name has a pending event.');
    }
    if (_hasSyncWaiter) {
      throw StateError('Component waitable $name has a synchronous waiter.');
    }
  }

  /// Marks this waitable as owning an active async copy.
  void beginCopy() {
    if (_copyState != _ComponentWaitableCopyState.idle || hasPendingEvent) {
      throw StateError('Component waitable $name is not idle.');
    }
    _copyState = _ComponentWaitableCopyState.copying;
  }

  /// Applies the copy result when its pending event is delivered.
  void finishCopy({required bool dropped}) {
    if (!hasActiveCopy) {
      throw StateError('Component waitable $name has no active copy.');
    }
    _copyState = dropped
        ? _ComponentWaitableCopyState.done
        : _ComponentWaitableCopyState.idle;
  }

  /// Requests cancellation of the active async copy.
  ///
  /// Returns the pending event if cancellation can be delivered immediately, or
  /// null when an asynchronous caller must wait for the usual waitable event.
  ComponentWaitableEvent? cancelCopy({
    required bool asynchronous,
    required void Function() requestCancel,
    required void Function() cancel,
  }) {
    if (_copyState != _ComponentWaitableCopyState.copying || _hasSyncWaiter) {
      throw StateError(
        'Component waitable $name has no cancellable active copy.',
      );
    }
    if (inWaitableSet && !asynchronous) {
      throw StateError('Component waitable $name is in a waitable set.');
    }
    if (!asynchronous && !hasPendingEvent) {
      throw UnsupportedError(
        'Synchronous component copy cancellation waits are not supported.',
      );
    }
    _copyState = _ComponentWaitableCopyState.cancellingCopy;
    requestCancel();
    if (!hasPendingEvent) {
      cancel();
    }
    if (!hasPendingEvent) {
      if (asynchronous) {
        return null;
      }
      throw StateError('Component waitable $name has no cancel event.');
    }
    return takePendingEvent();
  }

  /// Requests cancellation and waits for the resulting copy event.
  Future<ComponentWaitableEvent> cancelCopyWhenReady({
    required void Function() requestCancel,
    required void Function() cancel,
  }) async {
    if (_copyState != _ComponentWaitableCopyState.copying || _hasSyncWaiter) {
      throw StateError(
        'Component waitable $name has no cancellable active copy.',
      );
    }
    if (inWaitableSet) {
      throw StateError('Component waitable $name is in a waitable set.');
    }
    _copyState = _ComponentWaitableCopyState.cancellingCopy;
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
  void setPendingEvent(ComponentWaitableEvent Function() event) {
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
      throw StateError('Component waitable $name is in a waitable set.');
    }
    if (_hasSyncWaiter) {
      throw StateError(
        'Component waitable $name already has a synchronous waiter.',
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
  Future<ComponentWaitableEvent> waitForPendingEvent() async {
    if (hasPendingEvent) {
      return takePendingEvent();
    }
    if (_pendingEventWaiter != null) {
      throw StateError(
        'Component waitable $name already has a pending event waiter.',
      );
    }
    final waiter = Completer<void>();
    _pendingEventWaiter = waiter;
    try {
      await ComponentGuestCall.suspend(waiter.future);
    } finally {
      if (identical(_pendingEventWaiter, waiter)) {
        _pendingEventWaiter = null;
      }
    }
    return takePendingEvent();
  }

  /// Delivers and clears the pending event.
  ComponentWaitableEvent takePendingEvent() {
    final event = _pendingEvent;
    if (event == null) {
      throw StateError('Component waitable $name has no pending event.');
    }
    _pendingEvent = null;
    return event();
  }

  /// Moves this waitable into [set], or removes it from any set when null.
  void join(ComponentWaitableSet? set) {
    if (_hasSyncWaiter) {
      throw ComponentTrap(
        'waitable cannot be used synchronously while added to a waitable set',
        'Component waitable $name has a synchronous waiter.',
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

enum _ComponentWaitableCopyState { idle, copying, cancellingCopy, done }

/// A Component Model waitable set.
final class ComponentWaitableSet {
  /// Creates an empty waitable set with a debug [name].
  ComponentWaitableSet(String name) : _name = name;

  final String _name;
  final LinkedHashSet<ComponentWaitable> _waitables =
      LinkedHashSet<ComponentWaitable>.identity();
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  final _callbacks = <ComponentGuestCall>{};

  /// Debug label used in diagnostics.
  String get name => _name;

  /// Number of waitables in this set.
  int get length => _waitables.length;

  /// Whether this set contains no waitables.
  bool get isEmpty => _waitables.isEmpty;

  /// Whether any member has a pending event.
  bool get hasPendingEvent => _firstPendingWaitable() != null;

  /// Returns the next pending event, or [ComponentWaitableEvent.none].
  ComponentWaitableEvent poll() {
    final waitable = _firstPendingWaitable();
    if (waitable == null) {
      return ComponentWaitableEvent.none;
    }
    return waitable.takePendingEvent();
  }

  /// Waits until any member has a pending event.
  Future<ComponentWaitableEvent> wait() async {
    while (true) {
      final event = poll();
      if (!event.isNone) return event;
      final waiter = Completer<void>();
      _waiters.addLast(waiter);
      try {
        await ComponentGuestCall.suspend(waiter.future);
      } finally {
        _waiters.remove(waiter);
        _completePendingWaiters();
      }
    }
  }

  /// Waits for readiness or interruption, delivering only on the guest's turn.
  Future<ComponentWaitableEvent> waitUntil(
    Future<ComponentWaitableEvent> interrupt,
  ) async {
    while (true) {
      final event = poll();
      if (!event.isNone) return event;
      final waiter = Completer<void>();
      _waiters.addLast(waiter);
      try {
        final ready = await ComponentGuestCall.suspend(
          Future.any<ComponentWaitableEvent>([
            waiter.future.then((_) => ComponentWaitableEvent.none),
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
        'Component waitable set $name still contains waitables.',
      );
    }
    if (_waiters.isNotEmpty || _callbacks.isNotEmpty) {
      throw ComponentTrap(
        'cannot drop waitable set with waiters',
        'Component waitable set $name has active waiters.',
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

  void _add(ComponentWaitable waitable) {
    _waitables.add(waitable);
  }

  void _remove(ComponentWaitable waitable) {
    _waitables.remove(waitable);
  }

  ComponentWaitable? _firstPendingWaitable() {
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
final class ComponentWaitableHost {
  /// Creates a waitable host backed by [table] or a new resource table.
  ComponentWaitableHost({
    ComponentResourceTable? table,
    Iterable<ComponentWaitableResolver> waitableResolvers = const [],
  }) : table = table ?? ComponentResourceTable(),
       _waitableResolvers = <ComponentWaitableResolver>[...waitableResolvers] {
    _waitableType = this.table.defineType<ComponentWaitable>(
      'waitable',
      onDrop: (waitable) => waitable.dispose(),
    );
    _waitableSetType = this.table.defineType<ComponentWaitableSet>(
      'waitable-set',
      onDrop: (set) => set.dispose(),
    );
  }

  /// Resource table used for waitables and waitable sets.
  final ComponentResourceTable table;

  late final ComponentResourceType<ComponentWaitable> _waitableType;
  late final ComponentResourceType<ComponentWaitableSet> _waitableSetType;
  final List<ComponentWaitableResolver> _waitableResolvers;
  final ComponentCurrent<Object> _currentTask = ComponentCurrent<Object>();
  final Map<Object, _ComponentTaskCancellationState> _taskCancellationStates =
      Map<Object, _ComponentTaskCancellationState>.identity();
  final _ComponentTaskCancellationState _unscopedTaskCancellation =
      _ComponentTaskCancellationState();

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
  void addWaitableResolver(ComponentWaitableResolver resolver) {
    _waitableResolvers.add(resolver);
  }

  /// Inserts a waitable and returns its component table handle.
  int insertWaitable(ComponentWaitable waitable) {
    return table.insert<ComponentWaitable>(_waitableType, waitable);
  }

  /// Creates a waitable handle with a debug [name].
  int createWaitable(String name) {
    return insertWaitable(ComponentWaitable(name));
  }

  /// Binds a decoded canonical waitable-set definition.
  ComponentCanonicalWaitableOperation bindCanonicalDefinition(
    ComponentCanonicalDefinition definition,
  ) {
    if (!_isWaitableCanonicalKind(definition.kind)) {
      throw UnsupportedError(
        'Wasm component canonical ${definition.kind.name} is not a waitable-set operation.',
      );
    }
    return ComponentCanonicalWaitableOperation._(
      kind: definition.kind,
      cancellable: definition.isCancellable,
      host: this,
    );
  }

  /// Binds all decoded canonical waitable-set definitions in [component].
  ComponentCanonicalWaitableProgram bindCanonicalDefinitions(
    Component component,
  ) {
    return ComponentCanonicalWaitableProgram(
      operations: List<ComponentCanonicalWaitableOperation>.unmodifiable([
        for (final definition in component.canonicalDefinitions)
          bindCanonicalDefinition(definition),
      ]),
    );
  }

  /// Executes `waitable-set.new`.
  int waitableSetNew() {
    return table.insert<ComponentWaitableSet>(
      _waitableSetType,
      ComponentWaitableSet('waitable-set'),
    );
  }

  /// Executes `waitable.join`.
  void waitableJoin(int waitable, int waitableSet) {
    final value = _waitableForHandle(waitable);
    if (value == null) {
      throw StateError('Unknown component waitable handle: $waitable.');
    }
    void join(ComponentWaitableSet? set) {
      if (waitableSet == 0) {
        value.join(null);
        return;
      }
      value.join(set);
    }

    if (waitableSet == 0) {
      join(null);
    } else {
      table.borrow<ComponentWaitableSet, void>(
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
    final event = table.borrow<ComponentWaitableSet, ComponentWaitableEvent>(
      _waitableSetType,
      waitableSet,
      (set) => _pollWaitableSet(set, cancellable: cancellable),
    );
    return _writeEventToMemory(event, memory, pointer);
  }

  /// Executes `waitable-set.wait`.
  Future<ComponentWaitableEvent> waitableSetWait(
    int waitableSet, {
    bool cancellable = false,
  }) {
    return table.borrowAsync<ComponentWaitableSet, ComponentWaitableEvent>(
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
    final set = table.get<ComponentWaitableSet>(_waitableSetType, waitableSet);
    set.requireDroppable();
    table.drop<ComponentWaitableSet>(_waitableSetType, waitableSet);
  }

  /// Drops a host-created waitable handle.
  void dropWaitable(int waitable) {
    final value = table.get<ComponentWaitable>(_waitableType, waitable);
    value.drop();
    table.drop<ComponentWaitable>(_waitableType, waitable);
  }

  int _writeEventToMemory(
    ComponentWaitableEvent event,
    wasm.Memory memory,
    int pointer,
  ) {
    event.writePayloadToMemory(memory, pointer);
    return event.code.value;
  }

  ComponentWaitableEvent _pollWaitableSet(
    ComponentWaitableSet set, {
    required bool cancellable,
  }) {
    if (cancellable && deliverTaskCancellation()) {
      return ComponentWaitableEvent.taskCancelled;
    }
    return set.poll();
  }

  Future<ComponentWaitableEvent> _waitForWaitableSet(
    ComponentWaitableSet set, {
    required bool cancellable,
  }) {
    final immediate = _pollWaitableSet(set, cancellable: cancellable);
    if (!immediate.isNone) {
      return Future<ComponentWaitableEvent>.value(immediate);
    }
    if (!cancellable) {
      return set.wait();
    }
    final cancellationState = _taskCancellationState;
    if (cancellationState.waiter != null) {
      throw StateError(
        'Component task cancellation already has a cancellable waiter.',
      );
    }

    final waiter = Completer<void>();
    cancellationState.waiter = waiter;
    return set
        .waitUntil(
          waiter.future.then<ComponentWaitableEvent>(
            (_) => ComponentWaitableEvent.taskCancelled,
          ),
        )
        .then((event) {
          if (event.code == ComponentWaitableEventCode.taskCancelled) {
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
    if (task is ComponentCancellationDelivery) {
      task.deliverCancellation();
    }
    state.pending = false;
    return true;
  }

  _ComponentTaskCancellationState? get _existingTaskCancellationState {
    final task = _currentTask.current;
    return task == null
        ? _unscopedTaskCancellation
        : _taskCancellationStates[task];
  }

  _ComponentTaskCancellationState get _taskCancellationState =>
      _taskCancellationStateFor(_currentTask.current);

  _ComponentTaskCancellationState _taskCancellationStateFor(Object? task) {
    if (task == null) {
      return _unscopedTaskCancellation;
    }
    return _taskCancellationStates.putIfAbsent(
      task,
      _ComponentTaskCancellationState.new,
    );
  }

  ComponentWaitable? _waitableForHandle(int handle) {
    if (table.containsType<ComponentWaitable>(_waitableType, handle)) {
      return table.get<ComponentWaitable>(_waitableType, handle);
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

final class _ComponentTaskCancellationState {
  bool pending = false;
  Completer<void>? waiter;
}

/// Executable waitable-set canonical program for a decoded component.
final class ComponentCanonicalWaitableProgram {
  /// Creates a canonical waitable program from ordered [operations].
  const ComponentCanonicalWaitableProgram({required this.operations});

  /// Waitable operations in component canonical definition order.
  final List<ComponentCanonicalWaitableOperation> operations;

  /// Invokes a non-memory waitable operation.
  Object? invoke(int canonicalIndex, List<Object?> args) {
    final operation = _operationAt(canonicalIndex);
    switch (operation.kind) {
      case ComponentCanonicalKind.waitableSetNew:
        _expectArity(canonicalIndex, args, 0);
        return operation.waitableSetNew();
      case ComponentCanonicalKind.waitableSetDrop:
        _expectArity(canonicalIndex, args, 1);
        operation.waitableSetDrop(_expectHandle(canonicalIndex, args[0]));
        return null;
      case ComponentCanonicalKind.waitableJoin:
        _expectArity(canonicalIndex, args, 2);
        operation.waitableJoin(
          _expectHandle(canonicalIndex, args[0]),
          _expectNonNegativeInt(canonicalIndex, args[1], 'waitableSet'),
        );
        return null;
      default:
        throw StateError(
          'Component canonical ${operation.kind.name} requires memory invocation.',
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
      case ComponentCanonicalKind.waitableSetPoll:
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
      case ComponentCanonicalKind.waitableSetWait:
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

  ComponentCanonicalWaitableOperation _operationAt(int canonicalIndex) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical waitable index: $canonicalIndex.',
      );
    }
    return operations[canonicalIndex];
  }
}

/// Executable form of a canonical waitable-set operation.
final class ComponentCanonicalWaitableOperation {
  const ComponentCanonicalWaitableOperation._({
    required this.kind,
    required this.cancellable,
    required ComponentWaitableHost host,
  }) : _host = host;

  /// Canonical waitable-set operation kind.
  final ComponentCanonicalKind kind;

  /// Whether this wait or poll definition was decoded with cancellability.
  final bool cancellable;

  final ComponentWaitableHost _host;

  /// Executes `waitable-set.new`.
  int waitableSetNew() {
    _requireKind(ComponentCanonicalKind.waitableSetNew);
    return _host.waitableSetNew();
  }

  /// Executes `waitable-set.poll`.
  int waitableSetPollToMemory(
    int waitableSet,
    wasm.Memory memory,
    int pointer,
  ) {
    _requireKind(ComponentCanonicalKind.waitableSetPoll);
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
    _requireKind(ComponentCanonicalKind.waitableSetWait);
    return _host.waitableSetWaitToMemory(
      waitableSet,
      memory,
      pointer,
      cancellable: cancellable,
    );
  }

  /// Executes `waitable-set.drop`.
  void waitableSetDrop(int waitableSet) {
    _requireKind(ComponentCanonicalKind.waitableSetDrop);
    _host.waitableSetDrop(waitableSet);
  }

  /// Executes `waitable.join`.
  void waitableJoin(int waitable, int waitableSet) {
    _requireKind(ComponentCanonicalKind.waitableJoin);
    _host.waitableJoin(waitable, waitableSet);
  }

  void _requireKind(ComponentCanonicalKind expected) {
    if (kind != expected) {
      throw StateError(
        'Component canonical ${kind.name} cannot execute ${expected.name}.',
      );
    }
  }
}

bool _isWaitableCanonicalKind(ComponentCanonicalKind kind) {
  return kind == ComponentCanonicalKind.waitableSetNew ||
      kind == ComponentCanonicalKind.waitableSetWait ||
      kind == ComponentCanonicalKind.waitableSetPoll ||
      kind == ComponentCanonicalKind.waitableSetDrop ||
      kind == ComponentCanonicalKind.waitableJoin;
}

void _expectArity(int canonicalIndex, List<Object?> args, int expected) {
  if (args.length != expected) {
    throw StateError(
      'Component canonical waitable index $canonicalIndex expected '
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
      'Component canonical waitable index $canonicalIndex expected '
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
    'Component canonical waitable index $canonicalIndex expected pointer.',
  );
}

const int _maxU32 = 0xffffffff;

/// Runtime copy status evaluated when a pending event is delivered.
extension ComponentCanonicalWaitableCopyState on ComponentWaitable {
  /// Whether cancellation must take precedence when a pending event is delivered.
  bool get isCopyCancellationRequested =>
      _copyState == _ComponentWaitableCopyState.cancellingCopy;
}

/// Runtime delivery always polls in the resumed guest's turn.
extension ComponentCallbackWait on ComponentWaitableHost {
  /// Parks a callback until its exclusive lock and an event are available.
  Future<ComponentWaitableEvent> callbackEvent(
    ComponentGuestCall call,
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
        return set?.poll() ?? ComponentWaitableEvent.none;
      }
    }
    return ComponentWaitableEvent.taskCancelled;
  }
}
