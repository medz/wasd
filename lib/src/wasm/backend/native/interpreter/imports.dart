// ignore_for_file: public_member_api_docs

import 'dart:async';

import 'memory.dart';
import 'module.dart';
import 'runtime_global.dart';
import 'table.dart';
import 'vm.dart' show WasmFunctionReference;

typedef WasmHostFunction = Object? Function(List<Object?> args);
typedef WasmAsyncHostFunction = FutureOr<Object?> Function(List<Object?> args);

/// Converts a host callback once for each declaration in the importing module.
typedef WasmHostBinding = ({
  WasmHostFunction? sync,
  WasmAsyncHostFunction? async,
});

final class WasmTagImport {
  const WasmTagImport({
    required this.types,
    required this.typeIndex,
    required this.nominalTypeKey,
  });

  final List<WasmFunctionType> types;
  final int typeIndex;
  WasmFunctionType get type => types[typeIndex];
  final String nominalTypeKey;
}

final class WasmImports {
  const WasmImports({
    this.bindHost,
    this.functionReferences = const {},
    this.memories = const {},
    this.tables = const {},
    this.globals = const {},
    this.tags = const {},
  });

  final WasmHostBinding? Function(WasmImport import)? bindHost;
  final Map<(String, String), WasmFunctionReference> functionReferences;
  final Map<(String, String), WasmMemory> memories;
  final Map<(String, String), WasmTable> tables;
  final Map<(String, String), RuntimeGlobal> globals;
  final Map<(String, String), WasmTagImport> tags;
}
