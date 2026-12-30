import 'dart:async';
import 'dart:typed_data';

import 'backend/native/webassembly.dart'
    if (dart.library.js_interop) 'backend/js/webassembly.dart'
    as backend;
import 'instance.dart';
import 'module.dart';
import 'bindings.dart';

/// A compiled [module] and the [instance] linked from it.
final class WebAssembly {
  const WebAssembly._(this.module, this.instance);

  /// Compiled module, reusable for additional instances.
  final Module module;

  /// The instance created with the supplied imports.
  final Instance instance;

  /// Compiles raw [bytes] into a [Module].
  static Future<Module> compile(ByteBuffer bytes) => backend.compile(bytes);

  /// Compiles the bytes delivered by [source] into a [Module].
  ///
  /// Each event contributes only its visible byte range. A producer may reuse
  /// a buffer after the event is consumed. A read error stops compilation and
  /// is propagated to the caller.
  static Future<Module> compileStreaming(Stream<List<int>> source) =>
      backend.compileStreaming(source);

  /// Instantiates WebAssembly from [bytes] and optional [imports].
  static Future<WebAssembly> instantiate(
    ByteBuffer bytes, [
    Imports imports = const {},
  ]) => _link(compile(bytes), imports);

  /// Compiles [source] with [compileStreaming] and links the resulting module.
  static Future<WebAssembly> instantiateStreaming(
    Stream<List<int>> source, [
    Imports imports = const {},
  ]) => _link(compileStreaming(source), imports);

  static Future<WebAssembly> _link(
    Future<Module> compiled,
    Imports imports,
  ) async {
    final module = await compiled;
    return WebAssembly._(module, await instantiateModule(module, imports));
  }

  /// Instantiates a precompiled [module] and returns an [Instance].
  static Future<Instance> instantiateModule(
    Module module, [
    Imports imports = const {},
  ]) => backend.instantiateModule(module, imports);

  /// Validates whether [bytes] contains a valid WebAssembly module.
  static bool validate(ByteBuffer bytes) => backend.validate(bytes);
}
