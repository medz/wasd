import 'dart:typed_data';

import '../../errors.dart';
import '../../module.dart' as wasm;
import '../../bindings.dart' as wasm;
import '../../features.dart';
import 'interpreter/module.dart' as native_ir;
import 'interpreter/validator.dart' as native_validator;

class Module implements wasm.Module {
  Module.fromValidated(this.compiled, this._customSections);

  Module(ByteBuffer bytes, {Set<CoreFeature> features = const {}})
    : this.fromBytes(bytes.asUint8List(), features: features);

  Module.fromBytes(Uint8List bytes, {Set<CoreFeature> features = const {}})
    : _customSections = {} {
    try {
      final decoded = native_ir.WasmModule.decode(
        bytes,
        features: features,
        customSections: _customSections,
      );
      compiled = native_validator.WasmValidator.validateModule(decoded);
    } on FormatException catch (e) {
      throw CompileError(e.message, cause: e);
    } on UnsupportedError catch (e) {
      throw CompileError(e.message ?? e.toString(), cause: e);
    } on ArgumentError catch (e) {
      throw CompileError(e.message ?? e.toString(), cause: e);
    }
  }

  final Map<String, List<Uint8List>> _customSections;
  static final supportedFeatures = Set<CoreFeature>.unmodifiable(
    CoreFeature.values,
  );
  late final native_validator.ValidatedModule compiled;
  native_ir.WasmModule get decoded => compiled.module;
}

List<wasm.ModuleImportDescriptor> imports(wasm.Module module) => [
  for (final imp in (module as Module).decoded.imports)
    wasm.ModuleImportDescriptor(
      kind: _kind(imp.kind),
      module: imp.module,
      name: imp.name,
    ),
];

List<wasm.ModuleExportDescriptor> exports(wasm.Module module) => [
  for (final exp in (module as Module).decoded.exports)
    wasm.ModuleExportDescriptor(kind: _kind(exp.kind), name: exp.name),
];

List<ByteBuffer> customSections(wasm.Module module, String name) => [
  for (final payload
      in (module as Module)._customSections[name] ?? const <Uint8List>[])
    Uint8List.fromList(payload).buffer,
];

wasm.ExternKind _kind(int kind) => switch (kind) {
  native_ir.WasmImportKind.function ||
  native_ir.WasmImportKind.exactFunction => wasm.ExternKind.function,
  native_ir.WasmImportKind.table => wasm.ExternKind.table,
  native_ir.WasmImportKind.memory => wasm.ExternKind.memory,
  native_ir.WasmImportKind.global => wasm.ExternKind.global,
  native_ir.WasmImportKind.tag => wasm.ExternKind.tag,
  _ => throw UnsupportedError('Unsupported external kind: $kind'),
};
