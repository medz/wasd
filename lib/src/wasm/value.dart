part of 'bindings.dart';

/// Factory-backed kind marker for [Value] types.
enum ValueKind<T extends Value<T, V>, V extends Object?> {
  /// Function reference type.
  funcref(FuncRef.new, 'anyfunc'),

  /// External reference type.
  externref(ExternRef._),

  /// 32-bit floating-point number type.
  f32(Float32._),

  /// 64-bit floating-point number type.
  f64(Float64._),

  /// 32-bit integer type.
  i32(Int32._),

  /// 64-bit integer type.
  i64(Int64._),

  /// A 16-byte [ByteData] value. The interpreter copies the selected view
  /// into the guest and returns an independent copy on each read.
  v128(Vector128._),

  /// Nullable reference to any WebAssembly GC value in the interpreter.
  anyref(ReferenceValue._anyref),

  /// Nullable reference to a comparable GC value in the interpreter.
  eqref(ReferenceValue._eqref),

  /// Nullable reference to a boxed 31-bit integer in the interpreter.
  i31ref(ReferenceValue._i31ref),

  /// Nullable reference to a guest struct in the interpreter.
  structref(ReferenceValue._structref),

  /// Nullable reference to a guest array in the interpreter.
  arrayref(ReferenceValue._arrayref),

  /// Nullable reference to a guest exception in the interpreter.
  exnref(ReferenceValue._exnref),

  /// Nullable reference to the bottom GC type in the interpreter.
  nullref(ReferenceValue._nullref),

  /// Nullable reference to the bottom external type in the interpreter.
  nullexternref(ReferenceValue._nullexternref),

  /// Nullable reference to the bottom function type in the interpreter.
  nullfuncref(ReferenceValue._nullfuncref),

  /// Nullable reference to the bottom exception type in the interpreter.
  nullexnref(ReferenceValue._nullexnref);

  /// Creates a [ValueKind] from a concrete value factory and optional alias.
  const ValueKind(this._factory, [this.alias]);

  final T Function(V value) _factory;

  /// Alternative textual alias accepted for this kind.
  final String? alias;

  /// Creates a typed [Value] wrapper from raw [ref].
  T call(V ref) => _factory(ref);
}

/// Base wrapper for typed WebAssembly runtime values.
sealed class Value<T extends Value<T, V>, V extends Object?> {
  /// Creates a typed value wrapper from [ref].
  const Value._(this.ref);

  /// Wrapped raw runtime reference/value.
  final V ref;

  /// Kind marker of this concrete value.
  ValueKind<T, V> get kind;
}

/// Function reference value.
final class FuncRef extends Value<FuncRef, WasmFunction> implements WasmExtern {
  /// Wraps a Dart host callback or a guest function for use as a binding.
  const FuncRef(super.ref) : super._();

  @override
  ValueKind<FuncRef, WasmFunction> get kind => .funcref;

  /// Calls the guest function with its positional Wasm arguments.
  Object? call(List<Object?> arguments) => ref(arguments);
}

/// External reference value.
final class ExternRef extends Value<ExternRef, Object?> {
  const ExternRef._(super.ref) : super._();

  @override
  ValueKind<ExternRef, Object?> get kind => .externref;
}

/// An interpreter reference. Its declared kind determines which guest
/// references can be stored, and a concrete type may narrow it further.
final class ReferenceValue extends Value<ReferenceValue, Object?> {
  const ReferenceValue._anyref(super.ref) : kind = .anyref, super._();
  const ReferenceValue._eqref(super.ref) : kind = .eqref, super._();
  const ReferenceValue._i31ref(super.ref) : kind = .i31ref, super._();
  const ReferenceValue._structref(super.ref) : kind = .structref, super._();
  const ReferenceValue._arrayref(super.ref) : kind = .arrayref, super._();
  const ReferenceValue._exnref(super.ref) : kind = .exnref, super._();
  const ReferenceValue._nullref(super.ref) : kind = .nullref, super._();
  const ReferenceValue._nullexternref(super.ref)
    : kind = .nullexternref,
      super._();
  const ReferenceValue._nullfuncref(super.ref) : kind = .nullfuncref, super._();
  const ReferenceValue._nullexnref(super.ref) : kind = .nullexnref, super._();

  @override
  final ValueKind<ReferenceValue, Object?> kind;
}

/// 32-bit integer value.
final class Int32 extends Value<Int32, int> {
  const Int32._(super.ref) : super._();

  @override
  ValueKind<Int32, int> get kind => .i32;
}

/// 64-bit integer value backed by [BigInt] (Node-aligned `bigint` semantics).
final class Int64 extends Value<Int64, BigInt> {
  const Int64._(super.ref) : super._();

  @override
  ValueKind<Int64, BigInt> get kind => .i64;
}

/// 32-bit floating-point value.
final class Float32 extends Value<Float32, double> {
  const Float32._(super.ref) : super._();

  @override
  ValueKind<Float32, double> get kind => .f32;
}

/// 64-bit floating-point value.
final class Float64 extends Value<Float64, double> {
  const Float64._(super.ref) : super._();

  @override
  ValueKind<Float64, double> get kind => .f64;
}

/// 128-bit vector value.
final class Vector128 extends Value<Vector128, ByteData> {
  /// Creates a [Vector128] from a 16-byte [ByteData] reference.
  Vector128._(super.ref) : super._() {
    if (ref.lengthInBytes != 16) {
      throw ArgumentError.value(
        ref.lengthInBytes,
        'ref.lengthInBytes',
        'must be exactly 16 bytes',
      );
    }
  }

  @override
  ValueKind<Vector128, ByteData> get kind => .v128;
}
