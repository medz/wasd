import 'model.dart';
import 'context.dart';
import 'current.dart';
import 'execution.dart';
import 'waitable_set.dart';

const int _maxU32 = 0xffffffff;

/// Host-side Component Model thread identity.
final class ComponentThread {
  const ComponentThread._({
    required this.index,
    required this.context,
    required String name,
  }) : _name = name;

  /// Canonical thread table index.
  final int index;

  /// Thread-local storage owned by this thread.
  final ComponentContext context;

  final String _name;

  /// Debug label used in diagnostics.
  String get name => _name;
}

/// Host for thread identity and thread-local context canonical operations.
final class ComponentThreadHost {
  /// Creates a thread host with one implicit current thread.
  ComponentThreadHost({
    ComponentContextHost? contextHost,
    ComponentWaitableHost? waitableHost,
    int availableParallelism = 1,
  }) : contextHost = contextHost ?? ComponentContextHost(),
       _waitableHost = waitableHost {
    RangeError.checkValueInInterval(
      availableParallelism,
      1,
      _maxU32,
      'availableParallelism',
    );
    _availableParallelism = availableParallelism;
    final thread = _registerThread(
      name: 'implicit-thread',
      context: this.contextHost.currentContext,
    );
    _currentThread = ComponentCurrent<ComponentThread>(thread);
  }

  /// Context host used by current-thread execution.
  final ComponentContextHost contextHost;
  final ComponentWaitableHost? _waitableHost;

  final Map<int, ComponentThread> _threads = <int, ComponentThread>{};
  late final ComponentCurrent<ComponentThread> _currentThread;
  late final int _availableParallelism;
  int _nextThreadIndex = 0;

  /// Current thread.
  ComponentThread get currentThread => _currentThread.current!;

  /// Number of registered threads.
  int get threadCount => _threads.length;

  /// Creates a host-managed thread identity for future scheduling.
  ComponentThread createThread({
    String name = 'thread',
    ComponentContext? context,
  }) {
    return _registerThread(
      name: name,
      context: context ?? ComponentContext(name: '$name-context'),
    );
  }

  /// Runs [callback] with [thread] as the current thread and context.
  T runWithThread<T>(ComponentThread thread, T Function() callback) {
    _requireRegistered(thread);
    return _currentThread.run(
      thread,
      () => contextHost.runWithContext(thread.context, callback),
    );
  }

  /// Runs [callback] with [thread] as the current thread until it completes.
  Future<T> runWithThreadAsync<T>(
    ComponentThread thread,
    Future<T> Function() callback,
  ) async {
    _requireRegistered(thread);
    return await _currentThread.runAsync(
      thread,
      () => contextHost.runWithContextAsync(thread.context, callback),
    );
  }

  /// Executes `thread.index`.
  int threadIndex() {
    return currentThread.index;
  }

  /// Executes `thread.available-parallelism`.
  int threadAvailableParallelism() {
    return _availableParallelism;
  }

  /// Executes `thread.yield`.
  ///
  /// Returns `0` after yielding normally, or `1` when a cancellable yield
  /// delivers pending task cancellation.
  Future<int> threadYield({bool cancellable = false}) async {
    if (cancellable && (_waitableHost?.deliverTaskCancellation() ?? false)) {
      return 1;
    }
    await ComponentGuestCall.yieldTurn();
    if (cancellable && (_waitableHost?.deliverTaskCancellation() ?? false)) {
      return 1;
    }
    return 0;
  }

  /// Binds a decoded canonical thread definition.
  ComponentCanonicalThreadOperation bindCanonicalDefinition(
    ComponentCanonicalDefinition definition,
  ) {
    if (!_isSupportedThreadCanonicalKind(definition.kind)) {
      throw UnsupportedError(
        'Wasm component canonical ${definition.kind.name} is not a supported thread operation.',
      );
    }
    return ComponentCanonicalThreadOperation._(
      host: this,
      kind: definition.kind,
      shared: definition.isShared,
      cancellable: definition.isCancellable,
    );
  }

  /// Binds all decoded supported thread canonical definitions in [component].
  ComponentCanonicalThreadProgram bindCanonicalDefinitions(
    Component component,
  ) {
    return ComponentCanonicalThreadProgram(
      operations: List<ComponentCanonicalThreadOperation>.unmodifiable([
        for (final definition in component.canonicalDefinitions)
          bindCanonicalDefinition(definition),
      ]),
    );
  }

  ComponentThread _registerThread({
    required String name,
    required ComponentContext context,
  }) {
    if (_nextThreadIndex > _maxU32) {
      throw StateError('Component thread index overflow.');
    }
    final index = _nextThreadIndex++;
    final thread = ComponentThread._(
      index: index,
      context: context,
      name: name,
    );
    _threads[index] = thread;
    return thread;
  }

  void _requireRegistered(ComponentThread thread) {
    if (!identical(_threads[thread.index], thread)) {
      throw StateError('Unknown component thread: ${thread.index}.');
    }
  }
}

/// Executable supported-thread canonical program for a decoded component.
final class ComponentCanonicalThreadProgram {
  /// Creates a canonical thread program from ordered [operations].
  const ComponentCanonicalThreadProgram({required this.operations});

  /// Thread operations in component canonical definition order.
  final List<ComponentCanonicalThreadOperation> operations;

  /// Invokes the canonical thread operation at [canonicalIndex].
  Object? invoke(int canonicalIndex, List<Object?> args) {
    final operation = _operationAt(canonicalIndex);
    switch (operation.kind) {
      case ComponentCanonicalKind.threadIndex:
        _expectArity(canonicalIndex, args, 0);
        return operation.threadIndex();
      case ComponentCanonicalKind.threadAvailableParallelism:
        _expectArity(canonicalIndex, args, 0);
        return operation.threadAvailableParallelism();
      case ComponentCanonicalKind.threadYield:
        throw UnsupportedError(
          'Wasm component canonical thread.yield is asynchronous; use invokeAsync.',
        );
      default:
        throw UnsupportedError(
          'Wasm component canonical ${operation.kind.name} is not executable by the thread program.',
        );
    }
  }

  /// Invokes the asynchronous canonical thread operation at [canonicalIndex].
  Future<Object?> invokeAsync(int canonicalIndex, List<Object?> args) async {
    final operation = _operationAt(canonicalIndex);
    switch (operation.kind) {
      case ComponentCanonicalKind.threadYield:
        _expectArity(canonicalIndex, args, 0);
        return await operation.threadYield();
      default:
        return invoke(canonicalIndex, args);
    }
  }

  ComponentCanonicalThreadOperation _operationAt(int canonicalIndex) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical thread index: $canonicalIndex.',
      );
    }
    return operations[canonicalIndex];
  }
}

/// Executable form of a supported canonical thread operation.
final class ComponentCanonicalThreadOperation {
  const ComponentCanonicalThreadOperation._({
    required ComponentThreadHost host,
    required this.kind,
    required this.shared,
    required this.cancellable,
  }) : _host = host;

  final ComponentThreadHost _host;

  /// Canonical thread operation kind.
  final ComponentCanonicalKind kind;

  /// Whether the decoded definition used the shared flag.
  final bool shared;

  /// Whether the operation may deliver cooperative task cancellation.
  final bool cancellable;

  /// Executes `thread.index`.
  int threadIndex() {
    _requireKind(ComponentCanonicalKind.threadIndex);
    return _host.threadIndex();
  }

  /// Executes `thread.available-parallelism`.
  int threadAvailableParallelism() {
    _requireKind(ComponentCanonicalKind.threadAvailableParallelism);
    return _host.threadAvailableParallelism();
  }

  /// Executes `thread.yield`, returning `0` normally or `1` when cancellation
  /// is delivered.
  Future<int> threadYield() {
    _requireKind(ComponentCanonicalKind.threadYield);
    return _host.threadYield(cancellable: cancellable);
  }

  void _requireKind(ComponentCanonicalKind expected) {
    if (kind != expected) {
      throw StateError(
        'Component canonical ${kind.name} cannot execute ${expected.name}.',
      );
    }
  }
}

bool _isSupportedThreadCanonicalKind(ComponentCanonicalKind kind) {
  return kind == ComponentCanonicalKind.threadYield ||
      kind == ComponentCanonicalKind.threadIndex ||
      kind == ComponentCanonicalKind.threadAvailableParallelism;
}

void _expectArity(int canonicalIndex, List<Object?> args, int expected) {
  if (args.length != expected) {
    throw StateError(
      'Component canonical thread index $canonicalIndex expected '
      '$expected arguments, got ${args.length}.',
    );
  }
}
