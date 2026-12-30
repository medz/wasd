import 'dart:typed_data';

import 'backend/native/module.dart' as interpreter;
import 'backend/native/module.dart'
    if (dart.library.js_interop) 'backend/js/module.dart'
    as backend;
import 'features.dart';
import 'bindings.dart';

/// Module import descriptor metadata.
class ModuleImportDescriptor {
  /// Creates a module import descriptor.
  const ModuleImportDescriptor({
    required this.kind,
    required this.module,
    required this.name,
  });

  /// Kind of the imported value.
  final ExternKind kind;

  /// Source module name.
  final String module;

  /// Import name in the source module.
  final String name;
}

/// Module export descriptor metadata.
class ModuleExportDescriptor {
  /// Creates a module export descriptor.
  const ModuleExportDescriptor({required this.kind, required this.name});

  /// Kind of the exported value.
  final ExternKind kind;

  /// Export name.
  final String name;
}

/// Minimal module interface.
abstract interface class Module {
  /// Creates a module from raw [bytes].
  ///
  /// [features] adds explicitly supported extensions to the existing backend
  /// defaults. An empty set preserves default compilation behavior. Unsupported
  /// options and invalid modules throw `CompileError`; options are never ignored.
  factory Module(ByteBuffer bytes, {Set<CoreFeature> features}) =
      backend.Module;

  /// Compiles for the pure Dart interpreter, including on JavaScript platforms.
  ///
  /// Use with `Instance` or a budgeted `WasmStore`. The interpreter supports
  /// every option in [CoreFeature.values]. Defaults match the VM backend.
  factory Module.interpreted(ByteBuffer bytes, {Set<CoreFeature> features}) =
      interpreter.Module;

  /// Immutable set of explicit options supported by the selected backend.
  ///
  /// The Dart VM supports every [CoreFeature]. The JavaScript adapter
  /// currently supports no explicit options; its default compilation still
  /// follows the platform WebAssembly engine. This query does not enumerate
  /// features that a backend may accept by default.
  static Set<CoreFeature> get supportedFeatures =>
      backend.Module.supportedFeatures;

  /// Returns all import descriptors from [module].
  static List<ModuleImportDescriptor> imports(Module module) =>
      module is interpreter.Module
      ? interpreter.imports(module)
      : backend.imports(module);

  /// Returns all export descriptors from [module].
  static List<ModuleExportDescriptor> exports(Module module) =>
      module is interpreter.Module
      ? interpreter.exports(module)
      : backend.exports(module);

  /// Returns custom section contents by [name].
  static List<ByteBuffer> customSections(Module module, String name) =>
      module is interpreter.Module
      ? interpreter.customSections(module, name)
      : backend.customSections(module, name);
}
