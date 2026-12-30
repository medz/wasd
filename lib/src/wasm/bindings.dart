import 'dart:typed_data';

import 'backend/native/global.dart'
    if (dart.library.js_interop) 'backend/js/global.dart'
    as backend;
import 'backend/native/memory.dart'
    if (dart.library.js_interop) 'backend/js/memory.dart'
    as backend;
import 'backend/native/table.dart'
    if (dart.library.js_interop) 'backend/js/table.dart'
    as backend;
import 'backend/native/tag.dart'
    if (dart.library.js_interop) 'backend/js/tag.dart'
    as backend;

part 'global.dart';
part 'memory.dart';
part 'table.dart';
part 'tag.dart';
part 'value.dart';

/// The five kinds of external values that can cross a module boundary.
enum ExternKind {
  /// A host or guest function.
  function,

  /// A reference table.
  table,

  /// A linear memory.
  memory,

  /// A global variable.
  global,

  /// An exception tag.
  tag,
}

/// A function, memory, table, global or tag supplied to or exported by a module.
sealed class WasmExtern {}

/// The Dart calling convention for a WebAssembly function.
typedef WasmFunction = Object? Function(List<Object?> arguments);

/// A module's named values. Exports can serve directly as imports.
typedef ModuleBindings = Map<String, WasmExtern>;

/// Bindings grouped by the module name used in the import section.
typedef Imports = Map<String, ModuleBindings>;
