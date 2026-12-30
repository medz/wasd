import 'dart:convert';
import 'dart:js_interop';

import 'src/spec_execution.dart';

@JS('globalThis.wasdSpecReadText')
external JSString _jsSpecReadText(JSString path);

@JS('globalThis.wasdSpecReadBinary')
external JSUint8Array _jsSpecReadBinary(JSString path);

@JS('globalThis.wasdSpecSetResult')
external void _jsSpecSetResult(JSString payloadJson);

@JS('globalThis.wasdSpecSetError')
external void _jsSpecSetError(JSString payloadJson);

void main(List<String> args) {
  try {
    final manifest = specArgument(args, '--player-manifest');
    if (manifest == null || manifest.isEmpty) {
      throw ArgumentError('Missing required --player-manifest=<path>.');
    }
    final report = executeSpecManifest(
      jsonDecode(_jsSpecReadText(manifest.toJS).toDart) as Map<String, Object?>,
      readText: (path) => _jsSpecReadText(path.toJS).toDart,
      readBytes: (path) => _jsSpecReadBinary(path.toJS).toDart,
    );
    _jsSpecSetResult(const JsonEncoder.withIndent('  ').convert(report).toJS);
  } catch (error) {
    _jsSpecSetError(jsonEncode({'error': '$error'}).toJS);
    rethrow;
  }
}
