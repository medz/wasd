// ignore_for_file: public_member_api_docs

import 'imports.dart';
import 'module.dart';
import 'predecode.dart';
import 'value.dart';
import 'vm.dart' show WasmFunctionReference;

sealed class RuntimeFunction {
  const RuntimeFunction({
    required this.type,
    required this.declaredTypeIndex,
    required this.runtimeTypeDepth,
  });

  final WasmFunctionType type;
  final int declaredTypeIndex;
  final int runtimeTypeDepth;
  bool get isHost;
}

final class DefinedRuntimeFunction extends RuntimeFunction {
  DefinedRuntimeFunction({
    required super.type,
    required super.declaredTypeIndex,
    required super.runtimeTypeDepth,
    required this.localZeroValues,
    required this.instructions,
  });

  final List<WasmValue> localZeroValues;
  final List<Instruction> instructions;

  @override
  bool get isHost => false;
}

/// A linked guest function keeps its original VM and calling convention.
final class ImportedRuntimeFunction extends RuntimeFunction {
  ImportedRuntimeFunction({
    required super.type,
    required super.declaredTypeIndex,
    required this.target,
  }) : super(runtimeTypeDepth: target.function.runtimeTypeDepth);

  final WasmFunctionReference target;

  @override
  bool get isHost => false;
}

final class HostRuntimeFunction extends RuntimeFunction {
  const HostRuntimeFunction({
    required super.type,
    required super.declaredTypeIndex,
    required super.runtimeTypeDepth,
    required this.callback,
    this.asyncCallback,
    this.supportsSync = true,
  });

  final WasmHostFunction callback;
  final WasmAsyncHostFunction? asyncCallback;
  final bool supportsSync;

  @override
  bool get isHost => true;
}
