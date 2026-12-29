// Internal cooperative execution; deliberately absent from package entrypoints.
// ignore_for_file: public_member_api_docs

import 'dart:async';
import 'dart:collection';

import 'backpressure.dart';
import 'canonical_trap.dart';
import '../wasm/host_control_flow.dart';
import '../wasm/backend/native/interpreter/execution_error.dart';

final _executionKey = Object();
final _ownerKey = Object();
final _cleanupKey = Object();

final class _Failure {
  const _Failure(this.error, this.stack, [this.owner]);
  final Object error;
  final StackTrace stack;
  final Object? owner;
  Never rethrowError() => Error.throwWithStackTrace(error, stack);
}

bool _isDisposed(Object error) {
  while (error is WasmExecutionErrorContext) {
    error = error.cause;
  }
  return error is _Disposed;
}

final class _Outcome<T> {
  const _Outcome.value(this.value) : failure = null;
  const _Outcome.failed(this.failure) : value = null;
  final T? value;
  final _Failure? failure;
  T get result {
    failure?.rethrowError();
    return value as T;
  }
}

final class _Disposed implements Exception {
  const _Disposed();
  @override
  String toString() => 'Component execution store is disposed.';
}

/// No guest can run and the closed invocation has no external event source.
final class ComponentDeadlock implements Exception {
  const ComponentDeadlock();
  @override
  String toString() =>
      'Component deadlock: no runnable guest or pending host event.';
}

/// A store ticks only when the complete nested guest activation has blocked.
final class WASIComponentGuestStore {
  final _running = <WASIComponentGuestCall>[];
  final _ready = Queue<WASIComponentGuestCall>();
  final _live = <WASIComponentGuestCall>{};
  final _exclusive = <Object, WASIComponentGuestCall>{};
  final _deliveries = <void Function(), Object?>{};
  final _pendingCopies = <Future<void> Function(), Object?>{};
  final _aborting = <Future<void>>[];
  final _stopped = Completer<_Failure>();
  _Failure? _failure;
  _Failure? _controlFlow;
  bool _disposed = false;
  bool _aborted = false;
  bool _closedInvocation = false;
  bool _script = false;
  bool _draining = false;
  bool _checkingProgress = false;
  bool _tickScheduled = false;

  /// Drives a closed guest script without external host inputs. A returned
  /// continuation can depend on the next command until the caller settles it.
  Future<T> runClosed<T>(Future<T> Function() run) async {
    _script = true;
    _closedInvocation = true;
    try {
      final result = run();
      _postTick();
      _checkProgress();
      return await result;
    } finally {
      _closedInvocation = false;
    }
  }

  bool get _stranded =>
      _closedInvocation &&
      !stopped &&
      _live.any(_active) &&
      _running.isEmpty &&
      !_ready.any((call) => _eligible(call) && _active(call));

  void _checkProgress() {
    if (_checkingProgress || !_stranded) return;
    // Allow all microtask deliveries to post their events and reacquire a
    // turn. Explicit thread yields are separately tracked event sources.
    _checkingProgress = true;
    Timer.run(() {
      _checkingProgress = false;
      if (!_stranded) return;
      fail(
        const ComponentDeadlock(),
        StackTrace.current,
        owner: _live.first._owner,
      );
    });
  }

  static T withOwner<T>(Object owner, T Function() body) =>
      runZoned(body, zoneValues: {_ownerKey: owner});

  Object? get _currentOwner =>
      WASIComponentGuestCall.current?._owner ?? Zone.current[_ownerKey];
  Object? get failure => _failure?.error;
  Object? get failureOwner => _failure?.owner ?? _controlFlow?.owner;
  bool get stopped => _disposed || _failure != null || _controlFlow != null;
  bool get canRunDestructors =>
      !_aborted && _failure == null && _controlFlow == null;

  T runDestructor<T>(T Function() body) {
    try {
      return runZoned(body, zoneValues: {_cleanupKey: this});
    } catch (error, stack) {
      fail(error, stack);
      rethrow;
    }
  }

  void check() {
    _failure?.rethrowError();
    _controlFlow?.rethrowError();
    if (_disposed && !identical(Zone.current[_cleanupKey], this)) {
      throw const _Disposed();
    }
  }

  WASIComponentGuestCall start({
    required Object instance,
    required Future<void> Function(WASIComponentGuestCall call) body,
    WASIComponentBackpressure? backpressure,
    bool exclusive = false,
    bool synchronous = false,
    bool suspended = false,
    bool lockOnFailure = true,
    bool guest = true,
    void Function()? cancelBeforeStart,
    void Function()? onExit,
  }) {
    check();
    if (_disposed) throw const _Disposed();
    final call = WASIComponentGuestCall._(
      this,
      instance,
      exclusive,
      lockOnFailure,
      guest,
      backpressure,
      cancelBeforeStart,
      onExit,
    ).._suspended = suspended;
    if (synchronous) call._syncRoot = call;
    call._worker = suspended;
    _live.add(call);
    // _execute catches every failure; the store/settle owner observes it.
    unawaited(_execute(call, body));
    return call;
  }

  Future<void> _execute(
    WASIComponentGuestCall call,
    Future<void> Function(WASIComponentGuestCall call) body,
  ) async {
    try {
      final entry = _enter(call);
      if (entry != null) await entry;
      check();
      if (!call._cancelledBeforeStart) {
        await runZoned(() => body(call), zoneValues: {_executionKey: call});
      }
    } catch (error, stack) {
      if (call._lockOnFailure && !_isDisposed(error)) {
        if (error is WasmHostControlFlowException) {
          if (!stopped) {
            _controlFlow = _Failure(error, stack, call._owner);
            _aborted = true;
            _stop(_controlFlow!);
          }
        } else {
          fail(error, stack, owner: call._owner);
        }
      }
      call._resolve(
        _Outcome.failed(
          _failure ?? _controlFlow ?? _Failure(error, stack, call._owner),
        ),
      );
    } finally {
      _finish(call);
    }
  }

  Future<void>? _enter(WASIComponentGuestCall call) {
    if (call._suspended) {
      call._blocked = true;
      call._turn = null;
      call._permit = Completer<void>();
      return call._permit!.future;
    }
    final parent = WASIComponentGuestCall.current;
    if ((_running.isEmpty ||
            parent != null && identical(_running.last, parent)) &&
        _eligible(call)) {
      _activate(call);
      return null;
    }
    call._handoff();
    call._permit = Completer<void>();
    _ready.addLast(call);
    final pressure = call._backpressure;
    if (pressure != null && pressure.isActive) {
      unawaited(pressure.waitUntilReleased().then((_) => _tick()));
    }
    final permitted = call._permit!.future;
    _tick();
    return permitted;
  }

  bool _eligible(WASIComponentGuestCall call) =>
      call._cancelledBeforeStart ||
      ((call._readyWhen?.call() ?? true) &&
          (!call._exclusive ||
              _exclusive[call._instance] == null ||
              identical(_exclusive[call._instance], call)) &&
          (call._entered || !(call._backpressure?.isActive ?? false)));

  void _activate(WASIComponentGuestCall call) {
    if (call._exclusive && !call._cancelledBeforeStart) {
      _exclusive[call._instance] = call;
    }
    call._readyWhen = null;
    call._suspended = false;
    call._blocked = false;
    call._externalWait = !call._guest;
    call._entered = true;
    _running.add(call);
  }

  void _leave(WASIComponentGuestCall call) {
    if (_running.isEmpty || !identical(_running.last, call)) {
      throw StateError('Component guest activation lost its execution turn.');
    }
    _running.removeLast();
    call._blocked = true;
  }

  void _resume(WASIComponentGuestCall call, {WASIComponentGuestCall? from}) {
    _ready.remove(call);
    if (from != null && from != call) {
      call._turn = from._turn;
      call._syncRoot = from._syncRoot;
      from._turn = null;
      from._syncRoot = null;
    }
    _activate(call);
    final permit = call._permit!;
    call._permit = null;
    permit.complete();
  }

  // A direct switch transfers the return path as well as the execution turn.
  // A blocking synchronous call can only run ready threads in its own instance.
  void _dispatch(
    WASIComponentGuestCall call, [
    WASIComponentGuestCall? target,
  ]) {
    if (stopped) {
      call._handoff();
      return;
    }
    if (target != null) {
      _resume(target, from: call);
      return;
    }
    final root = call._syncRoot;
    if (root != null && !root._result.isCompleted) {
      for (final next in _ready) {
        if (!identical(next._instance, root._instance) || !_eligible(next)) {
          continue;
        }
        _resume(next, from: call);
        return;
      }
      fail(
        ComponentTrap('cannot block a synchronous task before returning'),
        StackTrace.current,
        owner: root._owner,
      );
      call._handoff();
      return;
    }
    call._syncRoot = null;
    call._handoff();
    _postTick();
  }

  void _tick() {
    if (_running.isNotEmpty || stopped || (_script && !_closedInvocation)) {
      return;
    }
    for (final call in _ready) {
      if (!_eligible(call) || !_active(call)) continue;
      _resume(call);
      return;
    }
    _checkProgress();
  }

  void _postTick() {
    if (_tickScheduled) return;
    _tickScheduled = true;
    Timer.run(() {
      _tickScheduled = false;
      _tick();
    });
  }

  void _releaseExclusive(WASIComponentGuestCall call) {
    if (identical(_exclusive[call._instance], call)) {
      _exclusive.remove(call._instance);
    }
  }

  void _finish(WASIComponentGuestCall call) {
    try {
      call._onExit?.call();
    } catch (error, stack) {
      fail(error, stack, owner: call._owner);
    }
    _running.remove(call);
    _ready.remove(call);
    _releaseExclusive(call);
    _live.remove(call);
    call._done.complete();
    _dispatch(call);
  }

  void fail(Object error, StackTrace stack, {Object? owner}) {
    if (_failure != null) return;
    _failure = _Failure(error, stack, owner ?? _currentOwner);
    _aborted = true;
    _stop(_failure!);
  }

  void _stop(_Failure failure) {
    if (!_stopped.isCompleted) _stopped.complete(failure);
    for (final call in _live.toList(growable: false)) {
      call._resolve(_Outcome.failed(failure));
      call._handoff();
      if (!call._initialHandoff.isCompleted) call._initialHandoff.complete();
      final permit = call._permit;
      call._permit = null;
      if (permit != null && !permit.isCompleted) permit.complete();
    }
    _ready.clear();
    for (final entry in _pendingCopies.entries.toList(growable: false)) {
      _aborting.add(
        Future<void>.sync(entry.key).then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            _failure ??= _Failure(error, stack, entry.value);
          },
        ),
      );
    }
  }

  void Function() retainPendingCopy(Future<void> Function() abort) {
    _pendingCopies[abort] = _currentOwner;
    return () => _pendingCopies.remove(abort);
  }

  void Function() retainDelivery(void Function() release) {
    var released = false;
    late void Function() deliver;
    deliver = () {
      if (released) return;
      released = true;
      _deliveries.remove(deliver);
      release();
    };
    _deliveries[deliver] = _currentOwner;
    return deliver;
  }

  // A closed script does not independently pump the host event loop between
  // commands. Drain unfinished calls, but do not create extra host turns for
  // detached workers or callbacks left parked by a completed task.
  bool _active(WASIComponentGuestCall call) =>
      stopped ||
      !(_draining &&
          _script &&
          ((call._worker && call._blocked) ||
              (call._callback && call.resolved)));

  Future<void> settle() async {
    _draining = true;
    try {
      _tick();
      await _settle(includeControlFlow: true);
    } finally {
      _draining = false;
    }
  }

  Future<void> _settle({required bool includeControlFlow}) async {
    while (true) {
      final active = _live.where(_active);
      if (active.isEmpty) break;
      await Future.any(active.map((call) => call._done.future));
    }
    if (stopped) {
      await Future.wait(_aborting);
      for (final entry in _deliveries.entries.toList(growable: false)) {
        try {
          entry.key();
        } catch (error, stack) {
          _failure ??= _Failure(error, stack, entry.value);
        }
      }
    }
    _failure?.rethrowError();
    if (includeControlFlow) _controlFlow?.rethrowError();
  }

  Future<void> dispose() async {
    if (!_disposed) {
      _aborted =
          _aborted ||
          _live.isNotEmpty ||
          _pendingCopies.isNotEmpty ||
          _deliveries.isNotEmpty;
      _disposed = true;
      _stop(
        _failure ??
            _controlFlow ??
            _Failure(const _Disposed(), StackTrace.current),
      );
    }
    await _settle(includeControlFlow: false);
  }
}

/// Result resolution, first guest handoff, and body exit are independent.
final class WASIComponentGuestCall {
  WASIComponentGuestCall._(
    this.store,
    this._instance,
    this._exclusive,
    this._lockOnFailure,
    this._guest,
    this._backpressure,
    this._cancelBeforeStart,
    this._onExit,
  ) : _owner = Zone.current[_ownerKey] {
    _turn = _initialHandoff;
  }
  final Object? _owner;
  final WASIComponentGuestStore store;
  final Object _instance;
  final bool _exclusive;
  final bool _lockOnFailure;
  final bool _guest;
  final WASIComponentBackpressure? _backpressure;
  final void Function()? _cancelBeforeStart;
  final void Function()? _onExit;
  final _result = Completer<_Outcome<Object?>>();
  final _initialHandoff = Completer<void>();
  final _done = Completer<void>();
  Completer<void>? _permit;
  Completer<void>? _turn;
  WASIComponentGuestCall? _syncRoot;
  bool _suspended = false;
  bool _worker = false;
  bool _callback = false;
  bool Function()? _readyWhen;
  bool get suspended => _suspended;
  bool get ready => store._ready.contains(this) && store._eligible(this);
  bool get resolved => _result.isCompleted;
  bool _externalWait = false;
  bool _entered = false;
  bool _blocked = false;
  bool _cancelledBeforeStart = false;

  static WASIComponentGuestCall? get current =>
      Zone.current[_executionKey] as WASIComponentGuestCall?;

  Future<void> get initialHandoff => _initialHandoff.future;
  Future<void> get bodyDone => _done.future;

  void resolve(Object? value) => _resolve(_Outcome.value(value));
  void _resolve(_Outcome<Object?> outcome) {
    if (!_result.isCompleted) _result.complete(outcome);
  }

  void _handoff() {
    final turn = _turn;
    _turn = null;
    if (turn != null && !turn.isCompleted) turn.complete();
  }

  void cancelBeforeStart() {
    if (_entered || _cancelledBeforeStart) return;
    _cancelledBeforeStart = true;
    _cancelBeforeStart?.call();
    resolve(null);
    _handoff();
    // No guest code or argument conversion is run for a cancelled entry.
    store._tick();
  }

  void releaseExclusive() => store._releaseExclusive(this);

  Future<Object?> result() async {
    await initialHandoff;
    final caller = current;
    final outcome = caller != null && !_result.isCompleted
        ? await caller.wait(_result.future, canonical: !_externalWait)
        : await _result.future;
    store.check();
    return outcome.result;
  }

  Future<T> wait<T>(
    Future<T> pending, {
    bool abortable = true,
    bool canonical = false,
  }) async {
    if (_blocked) return await pending;
    store.check();
    store._leave(this);
    final value = pending.then<_Outcome<T>>(
      _Outcome<T>.value,
      onError: (Object error, StackTrace stack) =>
          _Outcome<T>.failed(_Failure(error, stack)),
    );
    if (canonical) {
      store._dispatch(this);
    } else {
      _externalWait = true;
      _handoff();
      store._tick();
    }
    final outcome = abortable
        ? await Future.any<_Outcome<T>>([
            value,
            store._stopped.future.then(_Outcome<T>.failed),
          ])
        : await value;
    store.check();
    _permit = Completer<void>();
    store._ready.addLast(this);
    final permitted = _permit!.future;
    store._tick();
    await permitted;
    store.check();
    return outcome.result;
  }

  /// Only a parked implicit callback can be resumed by subtask.cancel.
  Future<void> resumeCancellation() async {
    if (!_callback || !ready) return;
    final handoff = _turn = Completer<void>();
    store._resume(this);
    await handoff.future;
    store.check();
  }

  Future<void> parkCallback(bool Function() readyWhen) async {
    releaseExclusive();
    _callback = true;
    try {
      await switchThread(yielding: true, readyWhen: readyWhen);
    } finally {
      _callback = false;
    }
  }

  void notify() => store._postTick();

  void resumeLater() {
    if (!_suspended) {
      throw ComponentTrap('cannot resume thread which is not suspended');
    }
    _suspended = false;
    store._ready.addLast(this);
  }

  Future<void> switchThread({
    bool yielding = false,
    bool promote = false,
    WASIComponentGuestCall? target,
    bool Function()? readyWhen,
  }) async {
    store.check();
    if (target != null) {
      if (identical(this, target) || (!promote && !target.suspended)) {
        throw ComponentTrap('cannot resume thread which is not suspended');
      }
      if (promote && !target.ready) target = null;
    }
    store._leave(this);
    final permit = _permit = Completer<void>();
    _suspended = !yielding;
    _readyWhen = readyWhen;
    if (yielding) store._ready.addLast(this);
    if (target == null && _syncRoot == null && yielding) {
      _handoff();
      store._postTick();
    } else {
      store._dispatch(this, target);
    }
    await permit.future;
    store.check();
  }

  static Future<void> yieldTurn() =>
      current?.switchThread(yielding: true) ??
      Future<void>.delayed(Duration.zero);

  /// Only a guest instruction parks the execution turn. A host can keep a
  /// stream listener alive after its import has already returned.
  static Future<T> suspend<T>(Future<T> pending) {
    final call = current;
    return call != null && call._guest
        ? call.wait(pending, canonical: true)
        : pending;
  }
}
