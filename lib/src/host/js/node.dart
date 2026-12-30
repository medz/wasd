import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'bytes.dart';

/// Node's process object. Browser shims without a Node runtime are excluded.
final nodeProcess = _process();

JSObject? _process() {
  final process = globalContext.getProperty<JSObject?>('process'.toJS);
  final version = process
      ?.getProperty<JSObject?>('versions'.toJS)
      ?.getProperty<JSAny?>('node'.toJS);
  return version == null ? null : process;
}

/// Looks up a Node built-in in either a CommonJS or an ES module.
JSObject? nodeBuiltin(String name) {
  final process = nodeProcess;
  if (process == null || !process.hasProperty('getBuiltinModule'.toJS).toDart) {
    return null;
  }
  return process.callMethod<JSObject?>('getBuiltinModule'.toJS, name.toJS);
}

/// Reads at [offset] and copies back only bytes written by Node.
int nodeRead(JSObject fs, int fd, Uint8List target, int offset) {
  final bytes = target.toJS;
  final count = _transfer(fs, 'readSync', fd, bytes, target.length, offset);
  copyBack(target, bytes, count);
  return count;
}

/// Writes just the selected guest slice at [offset].
int nodeWrite(JSObject fs, int fd, Uint8List source, int offset) =>
    _transfer(fs, 'writeSync', fd, source.toJS, source.length, offset);

int _transfer(
  JSObject fs,
  String operation,
  int fd,
  JSUint8Array bytes,
  int length,
  int offset,
) => fs
    .callMethodVarArgs<JSNumber>(operation.toJS, [
      fd.toJS,
      bytes,
      0.toJS,
      length.toJS,
      offset.toJS,
    ])
    .toDartDouble
    .toInt();
