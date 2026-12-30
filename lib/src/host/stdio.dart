import 'dart:typed_data';

export 'stdio_stub.dart' if (dart.library.io) 'native/stdio.dart';

/// Receives a detached chunk of bytes written to stdout or stderr.
typedef WASIOutputSink = void Function(Uint8List bytes);
