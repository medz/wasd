import 'canonical_trap.dart';
import 'model.dart';
import 'resource_table.dart';
import 'waitable_set.dart';

/// Canonical return value used when a subtask operation has not resolved yet.
const int componentSubtaskBlocked = 0xffffffff;

/// Component Model subtask states.
enum ComponentSubtaskState {
  /// The subtask has been created but has not started receiving arguments.
  starting(0),

  /// The subtask has started running.
  started(1),

  /// The subtask returned through `task.return`.
  returned(2),

  /// The subtask was cancelled before it started.
  cancelledBeforeStarted(3),

  /// The subtask was cancelled before returning a value.
  cancelledBeforeReturned(4);

  const ComponentSubtaskState(this.code);

  /// Canonical ABI integer state code.
  final int code;

  /// Whether this state is a final subtask state.
  bool get isResolved => code >= returned.code;
}

/// Caller-side state for a Component Model subtask.
final class ComponentSubtask {
  /// Creates a subtask in [state].
  ComponentSubtask({
    String name = 'subtask',
    ComponentSubtaskState state = ComponentSubtaskState.starting,
    void Function(ComponentSubtask subtask)? onCancel,
  }) : _name = name,
       _state = state,
       _onCancel = onCancel,
       waitable = ComponentWaitable(name);

  final String _name;
  int? _handle;
  ComponentSubtaskState _state;
  void Function(ComponentSubtask subtask)? _onCancel;
  bool _cancellationRequested = false;
  Future<void> Function()? _resumeCancellation;
  bool _resolveDelivered = false;
  void Function()? _onResolveDelivered;
  bool _hasResult = false;
  Object? _result;
  Object? _failure;
  StackTrace? _failureStackTrace;

  /// Waitable used for `waitable.join` and `SUBTASK` events.
  final ComponentWaitable waitable;

  /// Debug label used in diagnostics.
  String get name => _name;

  /// Current subtask state.
  ComponentSubtaskState get state => _state;

  /// Whether cancellation has already been requested.
  bool get cancellationRequested => _cancellationRequested;

  /// Whether the final subtask state has been delivered to the caller.
  bool get resolveDelivered => _resolveDelivered;

  /// Whether the subtask is in a final state.
  bool get resolved => _state.isResolved;

  /// Whether the subtask returned a result value.
  bool get hasResult => _hasResult;

  /// Result value returned by the callee task.
  Object? get result {
    if (!_hasResult) {
      throw StateError('Component subtask $name has no returned result.');
    }
    return _result;
  }

  /// Replaces the cancellation callback.
  set onCancel(void Function(ComponentSubtask subtask)? callback) {
    _onCancel = callback;
  }

  /// Adds a cancellation callback without replacing an existing callback.
  void addCancellationListener(
    void Function(ComponentSubtask subtask) callback,
  ) {
    final previous = _onCancel;
    if (previous == null) {
      _onCancel = callback;
      return;
    }
    _onCancel = (subtask) {
      previous(subtask);
      callback(subtask);
    };
  }

  /// Marks the subtask as started.
  void markStarted() {
    _requireNotDelivered();
    if (_state != ComponentSubtaskState.starting) {
      throw StateError('Component subtask $name cannot start from $_state.');
    }
    if (_cancellationRequested) {
      throw StateError(
        'Component subtask $name was asked to cancel before starting.',
      );
    }
    _state = ComponentSubtaskState.started;
    _publishProgress();
  }

  /// Resolves the subtask as returned.
  void markReturned({Object? result, bool hasResult = false}) {
    _requireNotDelivered();
    if (resolved) {
      throw StateError('Component subtask $name is already resolved.');
    }
    _hasResult = hasResult;
    _result = result;
    _state = ComponentSubtaskState.returned;
    _publishProgress();
  }

  /// Resolves this subtask with a trapped host or component failure.
  void markFailed(Object error, StackTrace stackTrace) {
    _requireNotDelivered();
    if (resolved) {
      throw StateError('Component subtask $name is already resolved.');
    }
    _failure = error;
    _failureStackTrace = stackTrace;
    _state = ComponentSubtaskState.returned;
    _publishProgress();
  }

  /// Confirms cancellation before the subtask started.
  void cancelBeforeStarted() {
    if (!_cancellationRequested) {
      throw StateError('Component subtask $name has no cancellation request.');
    }
    _resolve(ComponentSubtaskState.cancelledBeforeStarted);
  }

  /// Confirms cancellation after the subtask started but before returning.
  void cancelBeforeReturned() {
    if (!_cancellationRequested) {
      throw StateError('Component subtask $name has no cancellation request.');
    }
    _resolve(ComponentSubtaskState.cancelledBeforeReturned);
  }

  void _attachHandle(int handle) {
    _handle = handle;
    if (resolved && !resolveDelivered) {
      _publishProgress();
    }
  }

  void _requestCancellation() {
    _requireNotDelivered();
    if (_cancellationRequested) {
      throw StateError('Component subtask $name was already asked to cancel.');
    }
    _cancellationRequested = true;
    _onCancel?.call(this);
  }

  void _resolve(ComponentSubtaskState state) {
    _requireNotDelivered();
    if (resolved) {
      throw StateError('Component subtask $name is already resolved.');
    }
    _state = state;
    _publishProgress();
  }

  int _deliverResolve() {
    if (!resolved || _resolveDelivered) {
      throw StateError(
        'Component subtask $name has no unresolved final state.',
      );
    }
    _resolveDelivered = true;
    final release = _onResolveDelivered;
    _onResolveDelivered = null;
    try {
      release?.call();
    } catch (_) {
      if (_failure == null) rethrow;
    }
    final failure = _failure;
    if (failure != null) {
      Error.throwWithStackTrace(
        failure,
        _failureStackTrace ?? StackTrace.empty,
      );
    }
    return _state.code;
  }

  void _drop() {
    if (!_resolveDelivered) {
      throw ComponentTrap(
        'cannot drop a subtask which has not yet resolved',
        'Component subtask $name has not delivered its final state.',
      );
    }
    waitable.drop();
  }

  void _publishProgress() {
    final handle = _handle;
    if (handle == null) {
      return;
    }
    waitable.setPendingEvent(
      () => ComponentWaitableEvent(
        code: ComponentWaitableEventCode.subtask,
        payload1: handle,
        payload2: resolved ? _deliverResolve() : _state.code,
      ),
    );
  }

  void _requireNotDelivered() {
    if (_resolveDelivered) {
      throw StateError(
        'Component subtask $name has already delivered its final state.',
      );
    }
  }
}

/// Table-backed host for canonical subtask operations.
final class ComponentSubtaskHost {
  /// Creates a subtask host backed by [table] or a new resource table.
  ComponentSubtaskHost({ComponentResourceTable? table})
    : table = table ?? ComponentResourceTable() {
    _subtaskType = this.table.defineType<ComponentSubtask>('subtask');
  }

  /// Resource table used for subtasks.
  final ComponentResourceTable table;

  late final ComponentResourceType<ComponentSubtask> _subtaskType;

  /// Inserts [subtask] and returns its canonical handle.
  int insertSubtask(ComponentSubtask subtask) {
    final handle = table.insert<ComponentSubtask>(_subtaskType, subtask);
    subtask._attachHandle(handle);
    return handle;
  }

  /// Creates a subtask and returns its canonical handle.
  int createSubtask({
    String name = 'subtask',
    ComponentSubtaskState state = ComponentSubtaskState.starting,
    void Function(ComponentSubtask subtask)? onCancel,
  }) {
    return insertSubtask(
      ComponentSubtask(name: name, state: state, onCancel: onCancel),
    );
  }

  /// Resolves a subtask handle to its waitable, for `waitable.join`.
  ComponentWaitable? waitableForHandle(int handle) {
    if (!table.containsType<ComponentSubtask>(_subtaskType, handle)) {
      return null;
    }
    return table.get<ComponentSubtask>(_subtaskType, handle).waitable;
  }

  /// Binds a decoded canonical subtask definition.
  ComponentCanonicalSubtaskOperation bindCanonicalDefinition(
    ComponentCanonicalDefinition definition,
  ) {
    if (!_isSubtaskCanonicalKind(definition.kind)) {
      throw UnsupportedError(
        'Wasm component canonical ${definition.kind.name} is not a subtask operation.',
      );
    }
    return ComponentCanonicalSubtaskOperation._(
      kind: definition.kind,
      isAsync: definition.isAsync,
      host: this,
    );
  }

  /// Binds all decoded canonical subtask definitions in [component].
  ComponentCanonicalSubtaskProgram bindCanonicalDefinitions(
    Component component,
  ) {
    return ComponentCanonicalSubtaskProgram(
      operations: List<ComponentCanonicalSubtaskOperation>.unmodifiable([
        for (final definition in component.canonicalDefinitions)
          bindCanonicalDefinition(definition),
      ]),
    );
  }

  /// Executes `subtask.cancel`.
  int subtaskCancel(int subtask, {required bool isAsync}) {
    final value = table.get<ComponentSubtask>(_subtaskType, subtask);
    final event = _requestSubtaskCancellation(value, subtask, isAsync: isAsync);
    if (event != null) {
      return event;
    }
    if (isAsync) {
      return componentSubtaskBlocked;
    }
    throw UnsupportedError(
      'Synchronous component subtask cancellation waits require invokeAsync.',
    );
  }

  /// Executes `subtask.cancel` and waits when the operation is non-async.
  Future<int> subtaskCancelWhenReady(
    int subtask, {
    required bool isAsync,
  }) async {
    final value = table.get<ComponentSubtask>(_subtaskType, subtask);
    final event = _requestSubtaskCancellation(value, subtask, isAsync: isAsync);
    if (event != null) {
      return event;
    }
    final resume = value._resumeCancellation;
    if (resume != null) {
      await value.waitable.withSyncWaiter(resume);
      if (value.resolved) {
        return _expectSubtaskEvent(
          value,
          subtask,
          value.waitable.takePendingEvent(),
        );
      }
    }
    if (isAsync) {
      return componentSubtaskBlocked;
    }
    return value.waitable.withSyncWaiter(
      () => _waitForResolvedSubtaskEvent(value, subtask),
    );
  }

  /// Executes `subtask.drop`.
  void subtaskDrop(int subtask) {
    final value = table.get<ComponentSubtask>(_subtaskType, subtask);
    value._drop();
    table.drop<ComponentSubtask>(_subtaskType, subtask);
  }

  int? _requestSubtaskCancellation(
    ComponentSubtask subtask,
    int handle, {
    required bool isAsync,
  }) {
    if (subtask.resolveDelivered) {
      throw StateError(
        'Component subtask ${subtask.name} already delivered its state.',
      );
    }
    if (subtask.cancellationRequested) {
      throw StateError(
        'Component subtask ${subtask.name} was already asked to cancel.',
      );
    }
    if (subtask.waitable.inWaitableSet &&
        (!isAsync || subtask._resumeCancellation != null)) {
      throw ComponentTrap(
        'waitable cannot be used synchronously while added to a waitable set',
        'Component subtask ${subtask.name} is in a waitable set.',
      );
    }
    if (!subtask.resolved) {
      subtask._requestCancellation();
    }
    if (subtask.resolved && subtask.waitable.hasPendingEvent) {
      return _expectSubtaskEvent(
        subtask,
        handle,
        subtask.waitable.takePendingEvent(),
      );
    }
    return null;
  }

  Future<int> _waitForResolvedSubtaskEvent(
    ComponentSubtask subtask,
    int handle,
  ) async {
    while (true) {
      final event = await subtask.waitable.waitForPendingEvent();
      final state = _expectSubtaskEvent(subtask, handle, event);
      if (state >= ComponentSubtaskState.returned.code) {
        return state;
      }
    }
  }

  int _expectSubtaskEvent(
    ComponentSubtask subtask,
    int handle,
    ComponentWaitableEvent event,
  ) {
    if (event.code != ComponentWaitableEventCode.subtask ||
        event.payload1 != handle) {
      throw StateError(
        'Component subtask ${subtask.name} produced ${event.code.name} '
        'for handle ${event.payload1}, expected subtask for handle $handle.',
      );
    }
    return event.payload2;
  }
}

/// Executable subtask canonical program for a decoded component.
final class ComponentCanonicalSubtaskProgram {
  /// Creates a canonical subtask program from ordered [operations].
  const ComponentCanonicalSubtaskProgram({required this.operations});

  /// Subtask operations in component canonical definition order.
  final List<ComponentCanonicalSubtaskOperation> operations;

  /// Invokes a subtask operation.
  Object? invoke(int canonicalIndex, List<Object?> args) {
    final operation = _operationAt(canonicalIndex);
    switch (operation.kind) {
      case ComponentCanonicalKind.subtaskCancel:
        _expectArity(canonicalIndex, args, 1);
        return operation.subtaskCancel(
          _expectHandle(canonicalIndex, args.single),
        );
      case ComponentCanonicalKind.subtaskDrop:
        _expectArity(canonicalIndex, args, 1);
        operation.subtaskDrop(_expectHandle(canonicalIndex, args.single));
        return null;
      default:
        throw UnsupportedError(
          'Wasm component canonical ${operation.kind.name} is not executable by the subtask program.',
        );
    }
  }

  /// Invokes a subtask operation and waits for non-async cancellation.
  Future<Object?> invokeAsync(int canonicalIndex, List<Object?> args) async {
    final operation = _operationAt(canonicalIndex);
    switch (operation.kind) {
      case ComponentCanonicalKind.subtaskCancel:
        _expectArity(canonicalIndex, args, 1);
        return operation.subtaskCancelWhenReady(
          _expectHandle(canonicalIndex, args.single),
        );
      default:
        return invoke(canonicalIndex, args);
    }
  }

  ComponentCanonicalSubtaskOperation _operationAt(int canonicalIndex) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical subtask index: $canonicalIndex.',
      );
    }
    return operations[canonicalIndex];
  }
}

/// Executable form of a canonical subtask operation.
final class ComponentCanonicalSubtaskOperation {
  const ComponentCanonicalSubtaskOperation._({
    required this.kind,
    required this.isAsync,
    required ComponentSubtaskHost host,
  }) : _host = host;

  /// Canonical subtask operation kind.
  final ComponentCanonicalKind kind;

  /// Whether this canonical operation was decoded with the async flag.
  final bool isAsync;

  final ComponentSubtaskHost _host;

  /// Executes `subtask.cancel`.
  int subtaskCancel(int subtask) {
    _requireKind(ComponentCanonicalKind.subtaskCancel);
    return _host.subtaskCancel(subtask, isAsync: isAsync);
  }

  /// Executes `subtask.cancel`, waiting when the operation is non-async.
  Future<int> subtaskCancelWhenReady(int subtask) {
    _requireKind(ComponentCanonicalKind.subtaskCancel);
    return _host.subtaskCancelWhenReady(subtask, isAsync: isAsync);
  }

  /// Executes `subtask.drop`.
  void subtaskDrop(int subtask) {
    _requireKind(ComponentCanonicalKind.subtaskDrop);
    _host.subtaskDrop(subtask);
  }

  void _requireKind(ComponentCanonicalKind expected) {
    if (kind != expected) {
      throw StateError(
        'Component canonical ${kind.name} cannot execute ${expected.name}.',
      );
    }
  }
}

bool _isSubtaskCanonicalKind(ComponentCanonicalKind kind) {
  return kind == ComponentCanonicalKind.subtaskCancel ||
      kind == ComponentCanonicalKind.subtaskDrop;
}

void _expectArity(int canonicalIndex, List<Object?> args, int expected) {
  if (args.length != expected) {
    throw StateError(
      'Component canonical subtask index $canonicalIndex expected '
      '$expected arguments, got ${args.length}.',
    );
  }
}

int _expectHandle(int canonicalIndex, Object? value) {
  if (value is int && value > 0) {
    return value;
  }
  throw StateError(
    'Component canonical subtask index $canonicalIndex expected handle.',
  );
}

/// Runtime loan lifetime tied to final state delivery, including cancellation.
extension ComponentCanonicalSubtaskDelivery on ComponentSubtask {
  /// Routes cancellation to this task's parked callback alone.
  void bindCancellation(Future<void> Function() resume) {
    _resumeCancellation = resume;
  }

  /// Retains the call scope until the final subtask event reaches wasm.
  void retainCanonicalBorrows(void Function() release) {
    final previous = _onResolveDelivered;
    _onResolveDelivered = previous == null
        ? release
        : () {
            previous();
            release();
          };
  }

  /// Delivers a synchronous final state through the same loan cleanup path.
  int deliverCanonicalResolve() => _deliverResolve();
}
