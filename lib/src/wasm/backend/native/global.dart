import 'dart:typed_data';

import '../../global.dart' as wasm;
import '../../module.dart' show WasmFunction;
import '../../value.dart';
import 'interpreter/module.dart' as ir;
import 'interpreter/runtime_global.dart';
import 'interpreter/value.dart';
import 'reference_values.dart';

/// A value box that shares Wasm storage when imported or exported.
class Global<T extends Value<T, V>, V extends Object?>
    implements wasm.Global<T, V> {
  Global(this.descriptor, V initialValue)
    : _mutable = descriptor.mutable,
      _value = initialValue {
    if (descriptor.value == ValueKind.v128) host;
  }

  Global._fromRuntime(this.descriptor, RuntimeGlobal binding)
    : _mutable = binding.type.mutable,
      _value = null,
      _host = binding;

  final wasm.GlobalDescriptor<T, V> descriptor;
  final bool _mutable;
  Object? _value;
  RuntimeGlobal? _host;

  // Bind only when used by Wasm, preserving the existing standalone value box.
  RuntimeGlobal get host {
    final existing = _host;
    if (existing != null) return existing;
    final type = descriptor.value.carrier;
    final signature = descriptor.value.signature;
    final binding = RuntimeGlobal(
      type: ir.WasmGlobalType(
        valueType: type,
        valueTypeSignature: signature,
        mutable: _mutable,
      ),
      value: WasmValue.fromExternal(
        type,
        ReferenceValues.encode(signature, _value),
      ),
    );
    _host = binding;
    _value = null;
    return binding;
  }

  @override
  V get value {
    final binding = _host;
    if (binding == null) return _value as V;
    final value = _publicValue(binding.value);
    return ReferenceValues.decode(binding.type.valueTypeSignature, value) as V;
  }

  @override
  set value(V v) {
    if (!_mutable) throw StateError('Cannot set value of immutable global');
    final binding = _host;
    if (binding == null) {
      _value = v;
    } else {
      binding.setValue(
        WasmValue.fromExternal(
          binding.type.valueType,
          ReferenceValues.encode(
            binding.type.valueTypeSignature,
            v,
            binding.types,
          ),
        ),
      );
    }
  }
}

Object _publicValue(WasmValue value) => switch (value.type) {
  ir.WasmValueType.i64 => value.asI64(),
  _ => value.toExternal(),
};

wasm.Global fromRuntime(RuntimeGlobal binding) {
  Global<T, V> wrap<T extends Value<T, V>, V extends Object?>(
    ValueKind<T, V> kind,
  ) => Global<T, V>._fromRuntime(
    wasm.GlobalDescriptor<T, V>(value: kind, mutable: binding.type.mutable),
    binding,
  );
  final signature = binding.type.valueTypeSignature;
  final kind = ReferenceValues.kind(signature, binding.types);
  if (kind == ValueKind.externref) {
    return wrap<ExternRef, Object?>(ValueKind.externref);
  }
  if (kind == ValueKind.funcref) {
    return wrap<FuncRef, WasmFunction?>(ValueKind.funcref);
  }
  if (kind == ValueKind.v128) {
    return wrap<Vector128, ByteData>(ValueKind.v128);
  }
  if (kind is ValueKind<ReferenceValue, Object?>) {
    return wrap<ReferenceValue, Object?>(kind);
  }
  return switch (binding.type.valueType) {
    ir.WasmValueType.i32 => wrap<Int32, int>(ValueKind.i32),
    ir.WasmValueType.i64 => wrap<Int64, BigInt>(ValueKind.i64),
    ir.WasmValueType.f32 => wrap<Float32, double>(ValueKind.f32),
    ir.WasmValueType.f64 => wrap<Float64, double>(ValueKind.f64),
  };
}
