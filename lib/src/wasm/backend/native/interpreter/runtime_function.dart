// ignore_for_file: public_member_api_docs

import 'imports.dart';
import 'module.dart';
import 'predecode.dart';
import 'value.dart';
import 'vm.dart' show WasmFunctionReference;

sealed class RuntimeFunction {
  const RuntimeFunction({required this.type, required this.declaredTypeIndex});

  final WasmFunctionType type;
  final int declaredTypeIndex;
}

final class DefinedRuntimeFunction extends RuntimeFunction {
  const DefinedRuntimeFunction({
    required super.type,
    required super.declaredTypeIndex,
    required this.localZeroValues,
    required this.instructions,
  });

  final List<WasmValue> localZeroValues;
  final List<Instruction> instructions;
}

/// A linked guest function keeps its original VM and calling convention.
final class ImportedRuntimeFunction extends RuntimeFunction {
  const ImportedRuntimeFunction({
    required super.type,
    required super.declaredTypeIndex,
    required this.target,
  });

  final WasmFunctionReference target;
}

final class HostRuntimeFunction extends RuntimeFunction {
  const HostRuntimeFunction({
    required super.type,
    required super.declaredTypeIndex,
    required this.callback,
    this.asyncCallback,
    this.supportsSync = true,
  });

  final WasmHostFunction callback;
  final WasmAsyncHostFunction? asyncCallback;
  final bool supportsSync;
}
