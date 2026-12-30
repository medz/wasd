import 'model.dart';
import '../wasm/bindings.dart' as wasm;
import 'resource_table.dart';
import 'string_memory.dart';

/// Host-side representation of a Component Model `error-context`.
final class ComponentErrorContext {
  /// Creates an error context with a debug [message].
  const ComponentErrorContext(this.message);

  /// Debug message associated with the context.
  final String message;
}

/// Binds canonical `error-context.*` definitions to a resource table.
///
/// This host shares the canonical string memory adapter used by other component
/// memory-copy paths. Direct core `realloc` integration remains adapter work.
final class ComponentErrorContextHost {
  /// Creates an error-context host backed by [table] or a new resource table.
  ComponentErrorContextHost({ComponentResourceTable? table})
    : table = table ?? ComponentResourceTable() {
    _type = this.table.defineType<ComponentErrorContext>('error-context');
  }

  /// Resource table used by this host.
  final ComponentResourceTable table;

  late final ComponentResourceType<ComponentErrorContext> _type;

  /// Creates an error-context handle from [message].
  int create(String message) {
    return table.insert<ComponentErrorContext>(
      _type,
      ComponentErrorContext(message),
    );
  }

  /// Returns the debug message for [handle].
  String debugMessage(int handle) {
    return table.get<ComponentErrorContext>(_type, handle).message;
  }

  /// Drops [handle].
  void drop(int handle) {
    table.drop<ComponentErrorContext>(_type, handle);
  }

  /// Binds a decoded canonical error-context definition.
  ComponentCanonicalErrorContextOperation bindCanonicalDefinition(
    ComponentCanonicalDefinition definition,
  ) {
    if (!_isErrorContextCanonicalKind(definition.kind)) {
      throw UnsupportedError(
        'Wasm component canonical ${definition.kind.name} is not an error-context operation.',
      );
    }
    return ComponentCanonicalErrorContextOperation._(
      host: this,
      kind: definition.kind,
      stringEncoding: ComponentCanonicalStringEncoding.fromCanonicalOptions(
        definition.options,
      ),
    );
  }

  /// Binds all decoded canonical error-context definitions in [component].
  ComponentCanonicalErrorContextProgram bindCanonicalDefinitions(
    Component component,
  ) {
    return ComponentCanonicalErrorContextProgram(
      operations: List<ComponentCanonicalErrorContextOperation>.unmodifiable([
        for (final definition in component.canonicalDefinitions)
          bindCanonicalDefinition(definition),
      ]),
    );
  }
}

/// Executable error-context-only canonical program for a decoded component.
final class ComponentCanonicalErrorContextProgram {
  /// Creates a canonical error-context program from ordered [operations].
  const ComponentCanonicalErrorContextProgram({required this.operations});

  /// Error-context operations in component canonical definition order.
  final List<ComponentCanonicalErrorContextOperation> operations;

  /// Invokes the canonical error-context operation at [canonicalIndex].
  Object? invoke(int canonicalIndex, List<Object?> args) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical error-context index: $canonicalIndex.',
      );
    }

    final operation = operations[canonicalIndex];
    switch (operation.kind) {
      case ComponentCanonicalKind.errorContextNew:
        _expectArity(canonicalIndex, args, 1);
        return operation.create(_expectString(canonicalIndex, args.single));
      case ComponentCanonicalKind.errorContextDebugMessage:
        _expectArity(canonicalIndex, args, 1);
        return operation.debugMessage(
          _expectHandle(canonicalIndex, args.single),
        );
      case ComponentCanonicalKind.errorContextDrop:
        _expectArity(canonicalIndex, args, 1);
        operation.drop(_expectHandle(canonicalIndex, args.single));
        return null;
      default:
        throw UnsupportedError(
          'Wasm component canonical ${operation.kind.name} is not executable by the error-context program.',
        );
    }
  }

  /// Invokes the canonical error-context operation with canonical memory
  /// arguments and result storage.
  Object? invokeWithMemory(
    int canonicalIndex,
    wasm.Memory memory,
    List<Object?> args, {
    int? resultPointer,
    ComponentCanonicalRealloc? realloc,
  }) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical error-context index: $canonicalIndex.',
      );
    }

    final operation = operations[canonicalIndex];
    switch (operation.kind) {
      case ComponentCanonicalKind.errorContextNew:
        _expectArity(canonicalIndex, args, 2);
        _expectNoResultPointer(canonicalIndex, resultPointer);
        return operation.createFromMemory(
          memory,
          _expectInt(canonicalIndex, args[0], 'string pointer'),
          _expectInt(canonicalIndex, args[1], 'string length'),
        );
      case ComponentCanonicalKind.errorContextDebugMessage:
        _expectArity(canonicalIndex, args, 1);
        return operation.debugMessageIntoMemory(
          _expectHandle(canonicalIndex, args.single),
          memory,
          _requireResultPointer(canonicalIndex, resultPointer),
          _requireRealloc(canonicalIndex, realloc),
        );
      case ComponentCanonicalKind.errorContextDrop:
        _expectArity(canonicalIndex, args, 1);
        _expectNoResultPointer(canonicalIndex, resultPointer);
        operation.drop(_expectHandle(canonicalIndex, args.single));
        return null;
      default:
        throw UnsupportedError(
          'Wasm component canonical ${operation.kind.name} is not executable by the error-context program.',
        );
    }
  }
}

/// Executable form of a canonical error-context operation.
final class ComponentCanonicalErrorContextOperation {
  const ComponentCanonicalErrorContextOperation._({
    required this.host,
    required this.kind,
    required this.stringEncoding,
  });

  /// Host used by this operation.
  final ComponentErrorContextHost host;

  /// Canonical error-context operation kind.
  final ComponentCanonicalKind kind;

  /// Canonical string encoding configured by the decoded operation options.
  final ComponentCanonicalStringEncoding stringEncoding;

  /// Executes `error-context.new`.
  int create(String message) {
    _requireKind(ComponentCanonicalKind.errorContextNew);
    return host.create(message);
  }

  /// Executes `error-context.new` by reading a canonical string from [memory].
  int createFromMemory(wasm.Memory memory, int pointer, int length) {
    _requireKind(ComponentCanonicalKind.errorContextNew);
    return host.create(
      readComponentCanonicalString(memory, pointer, length, stringEncoding),
    );
  }

  /// Executes `error-context.debug-message`.
  String debugMessage(int handle) {
    _requireKind(ComponentCanonicalKind.errorContextDebugMessage);
    return host.debugMessage(handle);
  }

  /// Executes `error-context.debug-message` and writes the result to [memory].
  ComponentMemoryString debugMessageToMemory(
    int handle,
    wasm.Memory memory,
    ComponentCanonicalRealloc realloc,
  ) {
    _requireKind(ComponentCanonicalKind.errorContextDebugMessage);
    return writeComponentCanonicalString(
      memory,
      realloc,
      host.debugMessage(handle),
      stringEncoding,
    );
  }

  /// Executes `error-context.debug-message` and writes a `(ptr, len)` result.
  ComponentMemoryString debugMessageIntoMemory(
    int handle,
    wasm.Memory memory,
    int resultPointer,
    ComponentCanonicalRealloc realloc,
  ) {
    _requireKind(ComponentCanonicalKind.errorContextDebugMessage);
    final result = writeComponentCanonicalString(
      memory,
      realloc,
      host.debugMessage(handle),
      stringEncoding,
    );
    writeComponentMemoryStringRecord(memory, resultPointer, result);
    return result;
  }

  /// Executes `error-context.drop`.
  void drop(int handle) {
    _requireKind(ComponentCanonicalKind.errorContextDrop);
    host.drop(handle);
  }

  void _requireKind(ComponentCanonicalKind expected) {
    if (kind != expected) {
      throw StateError(
        'Component canonical ${kind.name} cannot execute ${expected.name}.',
      );
    }
  }
}

bool _isErrorContextCanonicalKind(ComponentCanonicalKind kind) {
  return kind == ComponentCanonicalKind.errorContextNew ||
      kind == ComponentCanonicalKind.errorContextDebugMessage ||
      kind == ComponentCanonicalKind.errorContextDrop;
}

void _expectArity(int canonicalIndex, List<Object?> args, int expected) {
  if (args.length != expected) {
    throw StateError(
      'Component canonical error-context index $canonicalIndex expected '
      '$expected arguments, got ${args.length}.',
    );
  }
}

String _expectString(int canonicalIndex, Object? value) {
  if (value is String) {
    return value;
  }
  throw StateError(
    'Component canonical error-context index $canonicalIndex expected a string message.',
  );
}

int _expectHandle(int canonicalIndex, Object? value) {
  if (value is int) {
    return value;
  }
  throw StateError(
    'Component canonical error-context index $canonicalIndex expected an i32 handle.',
  );
}

int _expectInt(int canonicalIndex, Object? value, String name) {
  if (value is int) {
    return value;
  }
  throw StateError(
    'Component canonical error-context index $canonicalIndex expected $name.',
  );
}

int _requireResultPointer(int canonicalIndex, int? resultPointer) {
  if (resultPointer != null) {
    return resultPointer;
  }
  throw StateError(
    'Component canonical error-context index $canonicalIndex requires a result pointer.',
  );
}

void _expectNoResultPointer(int canonicalIndex, int? resultPointer) {
  if (resultPointer == null) {
    return;
  }
  throw StateError(
    'Component canonical error-context index $canonicalIndex expected no result pointer.',
  );
}

ComponentCanonicalRealloc _requireRealloc(
  int canonicalIndex,
  ComponentCanonicalRealloc? realloc,
) {
  if (realloc != null) {
    return realloc;
  }
  throw UnsupportedError(
    'Component canonical error-context index $canonicalIndex requires a realloc callback.',
  );
}

/// Internal reference copies used by canonical component boundaries.
extension ComponentCanonicalErrorContextCopies on ComponentErrorContextHost {
  /// Copies the immutable context while keeping reference handles independent.
  int copyHandle(int handle) => table.insert(_type, table.get(_type, handle));
}
