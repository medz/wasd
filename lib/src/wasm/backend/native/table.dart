import '../../module.dart' show WasmFunction;
import '../../store.dart';
import '../../table.dart' as wasm;
import '../../value.dart';
import 'interpreter/module.dart' as ir;
import 'interpreter/table.dart';
import 'reference_values.dart';

class Table<T extends Value<T, V>, V extends Object?>
    implements wasm.Table<T, V> {
  Table(this.descriptor, [V? value])
    : _values = List<V?>.filled(
        _initialSize(descriptor),
        value,
        growable: true,
      );

  Table.inStore(WasmStore store, this.descriptor, V? value) {
    final binding = WasmTable(
      store: store,
      isTable64: descriptor.is64,
      refType: _refType,
      min: _initialSize(descriptor),
      max: descriptor.maximum,
      refTypeSignature: _signature,
    );
    if (value != null) binding.fillRange(0, binding.length, _encode(value));
    _host = binding;
  }

  ir.WasmRefType get _refType =>
      identical(descriptor.element, wasm.TableKind.funcref)
      ? ir.WasmRefType.funcref
      : ir.WasmRefType.externref;

  Table._fromRuntime(this.descriptor, WasmTable binding) : _host = binding;

  final wasm.TableDescriptor<T, V> descriptor;
  List<V?>? _values;
  WasmTable? _host;

  String get _signature =>
      _host?.refTypeSignature ?? descriptor.element.value.signature;

  WasmTable get host {
    final binding = prepareBinding();
    bind(binding);
    return binding;
  }

  WasmTable prepareBinding() {
    final existing = _host;
    if (existing != null) return existing;
    final values = _values!;
    final binding = WasmTable(
      isTable64: descriptor.is64,
      refType: _refType,
      min: values.length,
      max: descriptor.maximum,
      refTypeSignature: _signature,
    );
    for (var i = 0; i < values.length; i++) {
      binding[i] = _encode(values[i]);
    }
    return binding;
  }

  void bind(WasmTable binding) {
    final existing = _host;
    if (existing != null && !identical(existing, binding)) {
      throw StateError('Table binding changed during instantiation.');
    }
    _host = binding;
    _values = null;
  }

  Object? _encode(Object? value) {
    final encoded = ReferenceValues.encode(
      _signature,
      value,
      _host?.types ?? const [],
    );
    return encoded == -1 ? null : encoded;
  }

  @override
  int get length => _host?.length ?? _values!.length;

  @override
  V? get(int index) {
    final binding = _host;
    if (binding == null) return _values![index];
    return ReferenceValues.decode(_signature, binding[index] ?? -1) as V?;
  }

  @override
  void set(int index, V? value) {
    final binding = _host;
    if (binding == null) {
      _values![index] = value;
    } else {
      RangeError.checkValidIndex(index, binding, 'index', binding.length);
      binding[index] = _encode(value);
    }
  }

  @override
  int grow(int delta, [V? value]) {
    if (delta < 0) {
      throw ArgumentError.value(delta, 'delta', 'must be >= 0');
    }

    final binding = _host;
    if (binding != null) {
      final encoded = _encode(value);
      _checkGrowth(binding.length, delta, binding.max);
      final previous = binding.grow(delta, encoded);
      if (previous == -1) throw RangeError('Table maximum exceeded.');
      return previous;
    }
    final values = _values!;
    final oldLength = values.length;
    _checkGrowth(oldLength, delta, descriptor.maximum);
    final nextLength = oldLength + delta;

    values.length = nextLength;
    if (delta > 0) {
      values.fillRange(oldLength, nextLength, value);
    }
    return oldLength;
  }
}

void _checkGrowth(int length, int delta, int? maximum) {
  if (delta > 0x7fffffff - length ||
      (maximum != null && delta > maximum - length)) {
    throw RangeError('Table maximum exceeded.');
  }
}

int _initialSize(wasm.TableDescriptor descriptor) {
  if (descriptor.initial < 0) {
    throw ArgumentError.value(descriptor.initial, 'initial', 'must be >= 0');
  }
  if (descriptor.maximum != null && descriptor.maximum! < descriptor.initial) {
    throw ArgumentError.value(
      descriptor.maximum,
      'maximum',
      'must be >= initial',
    );
  }
  return descriptor.initial;
}

Table fromRuntime(WasmTable binding) {
  final signature =
      binding.refTypeSignature ??
      (binding.refType == ir.WasmRefType.externref ? '6f' : '70');
  Table<T, V> wrap<T extends Value<T, V>, V extends Object?>(
    wasm.TableKind<T, V> kind,
  ) => Table<T, V>._fromRuntime(
    binding.isTable64
        ? wasm.TableDescriptor<T, V>.i64(kind, binding.length, binding.max)
        : wasm.TableDescriptor<T, V>(kind, binding.length, binding.max),
    binding,
  );
  final kind = ReferenceValues.kind(signature, binding.types);
  if (kind == ValueKind.externref) {
    return wrap<ExternRef, Object?>(wasm.TableKind.externref);
  }
  if (kind == ValueKind.funcref) {
    return wrap<FuncRef, WasmFunction?>(wasm.TableKind.funcref);
  }
  return wrap<ReferenceValue, Object?>(
    wasm.TableKind.values.byName(kind.name)
        as wasm.TableKind<ReferenceValue, Object?>,
  );
}
