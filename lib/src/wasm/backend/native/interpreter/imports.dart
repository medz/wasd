// ignore_for_file: public_member_api_docs

import 'dart:async';

import 'import_key.dart';
import 'memory.dart';
import 'module.dart';
import 'runtime_global.dart';
import 'table.dart';
import 'vm.dart' show WasmFunctionReference;

typedef WasmHostFunction = Object? Function(List<Object?> args);
typedef WasmAsyncHostFunction = FutureOr<Object?> Function(List<Object?> args);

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
    this.functions = const {},
    this.asyncFunctions = const {},
    this.functionTypes = const {},
    this.functionTypeDepths = const {},
    this.functionReferences = const {},
    this.memories = const {},
    this.tables = const {},
    this.globals = const {},
    this.globalTypes = const {},
    this.globalBindings = const {},
    this.tags = const {},
  });

  final Map<String, WasmHostFunction> functions;
  final Map<String, WasmAsyncHostFunction> asyncFunctions;
  final Map<String, WasmFunctionType> functionTypes;
  final Map<String, int> functionTypeDepths;
  final Map<String, WasmFunctionReference> functionReferences;
  final Map<String, WasmMemory> memories;
  final Map<String, WasmTable> tables;
  final Map<String, Object?> globals;
  final Map<String, WasmGlobalType> globalTypes;
  final Map<String, RuntimeGlobal> globalBindings;
  final Map<String, WasmTagImport> tags;

  static String key(String module, String name) =>
      encodeImportKey(module, name);
}
