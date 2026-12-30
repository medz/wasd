import 'dart:typed_data';

import '../../host_control_flow.dart';
import '../../bindings.dart';
import 'exception.dart' as native_exception;
import 'interpreter/module.dart';
import 'interpreter/value.dart';
import 'interpreter/vm.dart';

final class HostCallbackFailure implements WasmHostControlFlowException {
  HostCallbackFailure(this.error, this.stack);

  final Object error;
  final StackTrace stack;

  Never rethrowOriginal() => Error.throwWithStackTrace(error, stack);
}

final class _ExternalReference implements WasmReference {
  const _ExternalReference(this.value);
  final Object value;

  @override
  bool operator ==(Object other) =>
      other is _ExternalReference && identical(other.value, value);

  @override
  int get hashCode => identityHashCode(value);
}

/// The interpreter uses the i32 stack category for references and SIMD.
/// The wire signature distinguishes these carriers at every public boundary.
extension RuntimeValueKind on ValueKind {
  String get signature => switch (this) {
    ValueKind.i32 => '7f',
    ValueKind.i64 => '7e',
    ValueKind.f32 => '7d',
    ValueKind.f64 => '7c',
    ValueKind.v128 => '7b',
    ValueKind.externref => '6f',
    ValueKind.funcref => '70',
    ValueKind.anyref => '6e',
    ValueKind.eqref => '6d',
    ValueKind.i31ref => '6c',
    ValueKind.structref => '6b',
    ValueKind.arrayref => '6a',
    ValueKind.exnref => '69',
    ValueKind.nullref => '71',
    ValueKind.nullexternref => '72',
    ValueKind.nullfuncref => '73',
    ValueKind.nullexnref => '74',
  };

  WasmValueType get carrier => switch (this) {
    ValueKind.i64 => WasmValueType.i64,
    ValueKind.f32 => WasmValueType.f32,
    ValueKind.f64 => WasmValueType.f64,
    _ => WasmValueType.i32,
  };
}

/// An opaque GC reference returned by an interpreted module.
///
/// Pass this object to a compatible guest parameter, table, global or tag.
/// Only the guest can access the underlying struct, array or boxed value.
final class WasmGcRef {
  WasmGcRef._(this._value);
  final WasmReference _value;
}

/// Converts embedding values without a process-wide table of guest objects.
abstract final class ReferenceValues {
  static final _targets = Expando<WasmFunctionReference>();
  static final _wrappers = Expando<WasmFunction>();

  static WasmFunctionReference? functionReference(Function function) =>
      _targets[function];

  static final _objects = Expando<WasmGcRef>();

  static ValueKind kind(String signature, List<WasmFunctionType> types) {
    return switch (signature) {
      '7f' => ValueKind.i32,
      '7e' => ValueKind.i64,
      '7d' => ValueKind.f32,
      '7c' => ValueKind.f64,
      '7b' => ValueKind.v128,
      _ => _referenceKind(
        WasmModule.parseReferenceSignature(signature)!.heapType,
        types,
      ),
    };
  }

  static ValueKind _referenceKind(int heapType, List<WasmFunctionType> types) =>
      switch (heapType) {
        HeapType.func => ValueKind.funcref,
        HeapType.extern => ValueKind.externref,
        HeapType.any => ValueKind.anyref,
        HeapType.eq => ValueKind.eqref,
        HeapType.i31 => ValueKind.i31ref,
        HeapType.struct => ValueKind.structref,
        HeapType.array => ValueKind.arrayref,
        HeapType.exn => ValueKind.exnref,
        HeapType.none => ValueKind.nullref,
        HeapType.noextern => ValueKind.nullexternref,
        HeapType.nofunc => ValueKind.nullfuncref,
        HeapType.noexn => ValueKind.nullexnref,
        >= 0 => switch (types[heapType].kind) {
          WasmCompositeTypeKind.function => ValueKind.funcref,
          WasmCompositeTypeKind.struct => ValueKind.structref,
          WasmCompositeTypeKind.array => ValueKind.arrayref,
        },
        _ => throw UnsupportedError('Unsupported heap type $heapType.'),
      };

  static bool needsConversion(WasmFunctionType type) {
    for (final signature in type.paramTypeSignatures) {
      if (_needsConversion(signature)) return true;
    }
    for (final signature in type.resultTypeSignatures) {
      if (_needsConversion(signature)) return true;
    }
    return false;
  }

  static bool _needsConversion(String signature) =>
      !const {'7f', '7e', '7d', '7c'}.contains(signature);

  static Object? encode(
    String? signature,
    Object? value, [
    List<WasmFunctionType> types = const [],
  ]) {
    if (signature == null || !_needsConversion(signature)) return value;
    if (signature == '7b') {
      return WasmV128(Uint8List.sublistView(value as ByteData));
    }
    final ref = WasmModule.parseReferenceSignature(signature)!;
    if (value == null) {
      if (ref.nullable) return -1;
      throw ArgumentError('A non-null reference is required.');
    }
    final heap = ref.heapType;
    if (heap == HeapType.extern) {
      return value is WasmGcRef
          ? WasmVm.externConvertAnyRef(value._value)
          : _ExternalReference(value);
    }
    if (heap == HeapType.func || (heap >= 0 && types[heap].isFunctionType)) {
      final function = value is Function ? _targets[value] : null;
      if (function == null) {
        throw ArgumentError('funcref requires a function from this backend.');
      }
      if (heap >= 0 && !function.matchesType(types, heap, exact: ref.exact)) {
        throw ArgumentError('Function has an incompatible guest type.');
      }
      return function;
    }
    if (value is native_exception.Exception && heap == HeapType.exn) {
      return value.host;
    }
    if (value is WasmGcRef &&
        WasmVm.matchesReference(value._value, types, heap, exact: ref.exact)) {
      return value._value;
    }
    throw ArgumentError('Reference does not match the declared guest type.');
  }

  static Object? decode(String? signature, Object? value) {
    if (signature == null || !_needsConversion(signature)) return value;
    if (signature == '7b') {
      return ByteData.sublistView(
        Uint8List.fromList((value as WasmV128).bytes),
      );
    }
    if (value == -1) return null;
    if (value is _ExternalReference) return value.value;
    if (value is WasmFunctionReference) return function(value);
    if (value is WasmGuestException) {
      return native_exception.Exception.fromRuntime(value);
    }
    final object =
        WasmModule.parseReferenceSignature(signature)!.heapType ==
            HeapType.extern
        ? WasmVm.anyConvertExternRef(value) as WasmReference
        : value as WasmReference;
    return _objects[object] ??= WasmGcRef._(object);
  }

  static WasmFunction function(
    WasmFunctionReference reference, {
    bool alwaysAsync = false,
  }) {
    final existing = _wrappers[reference];
    if (existing != null) return existing;
    final type = reference.function.type;
    final convert = needsConversion(type);
    Object? invoke(List<Object?> args) {
      try {
        if (args.length != type.params.length) {
          throw ArgumentError(
            'Function expects ${type.params.length} arguments.',
          );
        }
        final typed = [
          for (var i = 0; i < args.length; i++)
            WasmValue.fromExternal(
              type.params[i],
              convert
                  ? encode(
                      type.paramTypeSignatures[i],
                      args[i],
                      reference.types,
                    )
                  : args[i],
            ),
        ];
        final result = reference.invoke(typed);
        if (result is Future<List<WasmValue>>) {
          return result.then(
            (values) => _publicResults(convert ? type : null, values),
            onError: rethrowPublicError,
          );
        }
        return _publicResults(convert ? type : null, result);
      } catch (error, stack) {
        rethrowPublicError(error, stack);
      }
    }

    final WasmFunction wrapper = alwaysAsync
        ? (args) async => invoke(args)
        : invoke;
    _targets[wrapper] = reference;
    _wrappers[reference] = wrapper;
    return wrapper;
  }

  static Object? _publicResults(
    WasmFunctionType? type,
    List<WasmValue> results,
  ) {
    if (results.isEmpty) return null;
    if (type == null) {
      return results.length == 1
          ? results.single.toExternal()
          : WasmValue.encodeResults(results);
    }
    Object? result(int i) =>
        decode(type.resultTypeSignatures[i], results[i].toExternal());
    return results.length == 1
        ? result(0)
        : List<Object?>.generate(results.length, result, growable: false);
  }

  static List<Object?> decodeArguments(
    WasmFunctionType type,
    List<Object?> args,
  ) => [
    for (var i = 0; i < args.length; i++)
      decode(type.paramTypeSignatures[i], args[i]),
  ];

  static Object? encodeResults(
    WasmFunctionType type,
    Object? value,
    List<WasmFunctionType> types,
  ) {
    final signatures = type.resultTypeSignatures;
    if (signatures.isEmpty) return value;
    if (signatures.length == 1) return encode(signatures.single, value, types);
    if (value is! List || value.length != signatures.length) return value;
    return [
      for (var i = 0; i < signatures.length; i++)
        encode(signatures[i], value[i], types),
    ];
  }

  static Never rethrowPublicError(Object error, StackTrace stack) {
    if (error is HostCallbackFailure) error.rethrowOriginal();
    if (error is WasmGuestException) {
      Error.throwWithStackTrace(
        native_exception.Exception.fromRuntime(error),
        stack,
      );
    }
    Error.throwWithStackTrace(error, stack);
  }
}
