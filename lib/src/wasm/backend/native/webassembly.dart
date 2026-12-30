import 'dart:async';
import 'dart:typed_data';

import '../../errors.dart';
import '../../instance.dart' as wasm;
import '../../module.dart' as wasm;
import '../../bindings.dart' as wasm;
import 'instance.dart' as native_instance;
import 'module.dart' as native_module;

Future<wasm.Module> compile(ByteBuffer bytes) async =>
    _compile(bytes.asUint8List());

Future<wasm.Module> compileStreaming(Stream<List<int>> source) async {
  final bytes = BytesBuilder();
  await source.forEach(bytes.add);
  return _compile(bytes.takeBytes());
}

wasm.Module _compile(Uint8List bytes) {
  try {
    return native_module.Module.fromBytes(bytes);
  } on CompileError {
    rethrow;
  } catch (e) {
    throw CompileError(e.toString(), cause: e);
  }
}

Future<wasm.Instance> instantiateModule(
  wasm.Module module, [
  wasm.Imports imports = const {},
]) async {
  return native_instance.Instance(module, imports);
}

bool validate(ByteBuffer bytes) {
  try {
    native_module.Module(bytes);
    return true;
  } catch (_) {
    return false;
  }
}
