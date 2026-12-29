import 'backend/native/global.dart' as interpreter;
import 'backend/native/instance.dart' as interpreter;
import 'backend/native/memory.dart' as interpreter;
import 'backend/native/module.dart' as interpreter;
import 'backend/native/table.dart' as interpreter;
import 'backend/native/tag.dart' as interpreter;
import 'errors.dart';
import 'global.dart';
import 'host_control_flow.dart';
import 'instance.dart';
import 'memory.dart';
import 'module.dart';
import 'table.dart';
import 'tag.dart';
import 'value.dart';

/// An exhausted embedding budget. Guest exception handlers cannot catch it.
final class WasmLimitError extends RuntimeError
    implements WasmHostControlFlowException {
  /// Identifies the exhausted resource.
  WasmLimitError(super.message);
}

/// A shared budget and linking scope for the pure Dart interpreter.
///
/// Compile with [Module.interpreted] on any platform. Each instantiation,
/// start, call and resumption spends the same budget. Only the linked objects
/// hold references to each other. Keeping a store alive does not retain every
/// instance it created.
///
/// Limits count cumulative allocations, including growth. Releasing a Dart
/// object does not refund its allocation. Use a fresh store for a new budget.
/// These limits do not account for compilation, host work or Dart heap usage.
final class WasmStore {
  /// Supplies optional instruction, linear memory and table budgets.
  ///
  /// [fuel] counts dispatched instructions, including control instructions.
  /// [maxCallDepth] limits nested calls below the entry function.
  WasmStore({
    int? fuel,
    int? maxMemoryBytes,
    int? maxTableElements,
    this.maxCallDepth = 1024,
  }) : _fuel = _limit(fuel, 'fuel'),
       _memory = _limit(maxMemoryBytes, 'maxMemoryBytes'),
       _tables = _limit(maxTableElements, 'maxTableElements') {
    RangeError.checkNotNegative(maxCallDepth, 'maxCallDepth');
  }

  static int? _limit(int? value, String name) =>
      value == null ? null : RangeError.checkNotNegative(value, name);

  int? _fuel;
  int? _memory;
  int? _tables;

  /// Remaining instruction budget, or null when metering is disabled.
  int? get remainingFuel => _fuel;

  /// Maximum nested calls below an entry point. Tail calls reuse their frame.
  final int maxCallDepth;

  /// Links a compiled Dart module to this store and runs its start function.
  Instance instantiate(Module module, [Imports imports = const {}]) {
    if (module is! interpreter.Module) {
      throw LinkError('A WasmStore requires Module.interpreted on the web.');
    }
    return interpreter.Instance(module, imports, null, this);
  }

  /// Creates a linear memory charged to this store.
  Memory memory(MemoryDescriptor descriptor) =>
      interpreter.Memory(descriptor, store: this);

  /// Creates a table charged to this store.
  Table<T, V> table<T extends Value<T, V>, V extends Object?>(
    TableDescriptor<T, V> descriptor, [
    V? value,
  ]) => interpreter.Table<T, V>.inStore(this, descriptor, value);

  /// Creates a global compatible with the Dart interpreter.
  Global<T, V> global<T extends Value<T, V>, V extends Object?>(
    GlobalDescriptor<T, V> descriptor,
    V value,
  ) => interpreter.Global<T, V>(descriptor, value);

  /// Creates an exception tag compatible with the Dart interpreter.
  Tag tag(TagDescriptor descriptor) => interpreter.Tag(descriptor);
}

/// Kept out of the package exports. Only interpreter operations spend budgets.
extension StoreAccounting on WasmStore {
  /// Debits one interpreter dispatch.
  void consumeInstruction() {
    final remaining = _fuel!;
    if (remaining == 0) throw WasmLimitError('Instruction budget exhausted.');
    _fuel = remaining - 1;
  }

  /// Ensures that imported state has the same budget.
  void checkImport(WasmStore? owner) {
    if (!identical(this, owner)) {
      throw LinkError(
        'Imported memory, table or function belongs to another store.',
      );
    }
  }

  /// Reserves linear memory before allocating its backing buffer.
  bool reserveMemory(int bytes) {
    final remaining = _memory;
    if (remaining == null) return true;
    if (remaining < bytes) return false;
    _memory = remaining - bytes;
    return true;
  }

  /// Reserves table slots before resizing the backing list.
  bool reserveTable(int elements) {
    final remaining = _tables;
    if (remaining == null) return true;
    if (remaining < elements) return false;
    _tables = remaining - elements;
    return true;
  }
}
