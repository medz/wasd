import 'model.dart';
import 'current.dart';

/// Current Canonical ABI limit for `context.get/set` indexes.
const int componentContextSlotCount = 2;

const int _maxU32 = 0xffffffff;

/// Thread-local storage for Component Model `context.get/set`.
final class ComponentContext {
  /// Creates a context with zero-initialized i32 storage.
  ComponentContext({
    String name = 'context',
    Iterable<int> initialSlots = const [],
  }) : _name = name,
       _slots = List<int>.filled(componentContextSlotCount, 0) {
    var index = 0;
    for (final value in initialSlots) {
      if (index >= componentContextSlotCount) {
        throw StateError('Component context $name has too many initial slots.');
      }
      set(index, value);
      index++;
    }
  }

  final String _name;
  final List<int> _slots;

  /// Debug label used in diagnostics.
  String get name => _name;

  /// Returns the i32 bit pattern stored in [index].
  int get(int index) {
    _checkIndex(index);
    return _slots[index];
  }

  /// Stores the i32 bit pattern [value] in [index].
  void set(int index, int value) {
    _checkIndex(index);
    RangeError.checkValueInInterval(value, 0, _maxU32, 'value');
    _slots[index] = value;
  }

  void _checkIndex(int index) {
    RangeError.checkValueInInterval(
      index,
      0,
      componentContextSlotCount - 1,
      'contextIndex',
    );
  }
}

/// Host for canonical `context.get` and `context.set` operations.
final class ComponentContextHost {
  /// Creates a context host with a default current context.
  ComponentContextHost({ComponentContext? context})
    : _currentContext = ComponentCurrent<ComponentContext>(
        context ?? ComponentContext(),
      );

  final ComponentCurrent<ComponentContext> _currentContext;

  /// Current thread-local context.
  ComponentContext get currentContext => _currentContext.current!;

  /// Runs [callback] with [context] as the current thread-local context.
  T runWithContext<T>(ComponentContext context, T Function() callback) {
    return _currentContext.run(context, callback);
  }

  /// Runs [callback] with [context] as the current context until it completes.
  Future<T> runWithContextAsync<T>(
    ComponentContext context,
    Future<T> Function() callback,
  ) async {
    return await _currentContext.runAsync(context, callback);
  }

  /// Executes `context.get`.
  int contextGet(int index) {
    return currentContext.get(index);
  }

  /// Executes `context.set`.
  void contextSet(int index, int value) {
    currentContext.set(index, value);
  }

  /// Binds a decoded canonical context definition.
  ComponentCanonicalContextOperation bindCanonicalDefinition(
    ComponentCanonicalDefinition definition,
  ) {
    if (!_isContextCanonicalKind(definition.kind)) {
      throw UnsupportedError(
        'Wasm component canonical ${definition.kind.name} is not a context operation.',
      );
    }
    final index = definition.contextIndex;
    if (index == null || index >= componentContextSlotCount) {
      throw StateError('Unknown component context index: $index.');
    }
    return ComponentCanonicalContextOperation._(
      host: this,
      kind: definition.kind,
      index: index,
    );
  }

  /// Binds all decoded canonical context definitions in [component].
  ComponentCanonicalContextProgram bindCanonicalDefinitions(
    Component component,
  ) {
    return ComponentCanonicalContextProgram(
      operations: List<ComponentCanonicalContextOperation>.unmodifiable([
        for (final definition in component.canonicalDefinitions)
          bindCanonicalDefinition(definition),
      ]),
    );
  }
}

/// Executable context-only canonical program for a decoded component.
final class ComponentCanonicalContextProgram {
  /// Creates a canonical context program from ordered [operations].
  const ComponentCanonicalContextProgram({required this.operations});

  /// Context operations in component canonical definition order.
  final List<ComponentCanonicalContextOperation> operations;

  /// Invokes the canonical context operation at [canonicalIndex].
  Object? invoke(int canonicalIndex, List<Object?> args) {
    final operation = _operationAt(canonicalIndex);
    switch (operation.kind) {
      case ComponentCanonicalKind.contextGet:
        _expectArity(canonicalIndex, args, 0);
        return operation.contextGet();
      case ComponentCanonicalKind.contextSet:
        _expectArity(canonicalIndex, args, 1);
        operation.contextSet(_expectI32(canonicalIndex, args.single));
        return null;
      default:
        throw UnsupportedError(
          'Wasm component canonical ${operation.kind.name} is not executable by the context program.',
        );
    }
  }

  ComponentCanonicalContextOperation _operationAt(int canonicalIndex) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical context index: $canonicalIndex.',
      );
    }
    return operations[canonicalIndex];
  }
}

/// Executable form of a canonical context operation.
final class ComponentCanonicalContextOperation {
  const ComponentCanonicalContextOperation._({
    required ComponentContextHost host,
    required this.kind,
    required this.index,
  }) : _host = host;

  final ComponentContextHost _host;

  /// Canonical context operation kind.
  final ComponentCanonicalKind kind;

  /// Context slot index targeted by this operation.
  final int index;

  /// Executes `context.get`.
  int contextGet() {
    _requireKind(ComponentCanonicalKind.contextGet);
    return _host.contextGet(index);
  }

  /// Executes `context.set`.
  void contextSet(int value) {
    _requireKind(ComponentCanonicalKind.contextSet);
    _host.contextSet(index, value);
  }

  void _requireKind(ComponentCanonicalKind expected) {
    if (kind != expected) {
      throw StateError(
        'Component canonical ${kind.name} cannot execute ${expected.name}.',
      );
    }
  }
}

bool _isContextCanonicalKind(ComponentCanonicalKind kind) =>
    kind == ComponentCanonicalKind.contextGet ||
    kind == ComponentCanonicalKind.contextSet;

void _expectArity(int canonicalIndex, List<Object?> args, int expected) {
  if (args.length != expected) {
    throw StateError(
      'Component canonical context index $canonicalIndex expected '
      '$expected arguments, got ${args.length}.',
    );
  }
}

int _expectI32(int canonicalIndex, Object? value) {
  if (value is int && value >= 0 && value <= _maxU32) {
    return value;
  }
  throw StateError(
    'Component canonical context index $canonicalIndex expected i32.',
  );
}

/// Runtime-only context binding for a canonical invocation's full lifetime.
extension ComponentCanonicalContextBinding on ComponentContextHost {
  /// Preserves this invocation's TLS context across asynchronous continuations.
  T runWithCanonicalContext<T>(
    ComponentContext context,
    T Function() callback,
  ) => _currentContext.runWithLifetime(context, callback);
}
