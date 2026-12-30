import 'backend/native/instance.dart' as interpreter;
import 'backend/native/module.dart' as interpreter;
import 'backend/native/instance.dart'
    if (dart.library.js_interop) 'backend/js/instance.dart'
    as backend;
import 'module.dart';
import 'bindings.dart';

/// Minimal WebAssembly instance interface.
abstract interface class Instance {
  /// Creates an instance from [module] and optional [imports].
  factory Instance(Module module, [Imports imports = const {}]) =>
      module is interpreter.Module
      ? interpreter.Instance(module, imports)
      : backend.Instance(module, imports);

  /// Read-only names bound to this instance's exported values.
  ModuleBindings get exports;
}
