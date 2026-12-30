import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import '../process.dart';
import 'node.dart';

/// Whether host call diagnostics are enabled.
const bool traceSyscalls = bool.fromEnvironment('WASI_TRACE');

/// Writes a diagnostic to the host log.
void trace(String message) => print(message);

/// Minimum CPU clock increment, in nanoseconds, if available.
int? cpuClockResolution({required bool thread}) =>
    cpuClockNanos(thread: thread) == null ? null : 1000;

/// Whether the current host thread could synchronously wait.
bool sleepForNanos(int nanos) {
  if (nanos <= 0) {
    return true;
  }
  final atomics = globalContext.getProperty<JSObject?>('Atomics'.toJS);
  final sharedArrayBufferConstructor = globalContext.getProperty<JSFunction?>(
    'SharedArrayBuffer'.toJS,
  );
  final int32ArrayConstructor = globalContext.getProperty<JSFunction?>(
    'Int32Array'.toJS,
  );
  if (atomics == null ||
      sharedArrayBufferConstructor == null ||
      int32ArrayConstructor == null) {
    return false;
  }

  final milliseconds = (nanos / 1000000).ceil();
  try {
    final buffer = sharedArrayBufferConstructor.callAsConstructor<JSObject>(
      4.toJS,
    );
    final array = int32ArrayConstructor.callAsConstructor<JSObject>(buffer);
    atomics.callMethodVarArgs<JSAny?>('wait'.toJS, [
      array,
      0.toJS,
      0.toJS,
      milliseconds.toJS,
    ]);
    return true;
  } catch (_) {
    return false;
  }
}

/// Elapsed CPU time for this process or its current thread.
BigInt? cpuClockNanos({required bool thread}) {
  try {
    final process = nodeProcess;
    if (process == null) return null;
    final name = thread ? 'threadCpuUsage' : 'cpuUsage';
    final callback = process.getProperty<JSAny?>(name.toJS);
    if (callback == null || !callback.typeofEquals('function')) return null;
    final result = process.callMethodVarArgs<JSAny?>(name.toJS, const []);
    if (result == null || !result.isA<JSObject>()) return null;
    final usage = result as JSObject;
    final user = usage.getProperty<JSAny?>('user'.toJS);
    final system = usage.getProperty<JSAny?>('system'.toJS);
    if (user == null ||
        !user.isA<JSNumber>() ||
        system == null ||
        !system.isA<JSNumber>()) {
      return null;
    }
    final userMicros = (user as JSNumber).toDartDouble;
    final systemMicros = (system as JSNumber).toDartDouble;
    if (!userMicros.isFinite ||
        !systemMicros.isFinite ||
        userMicros < 0 ||
        systemMicros < 0 ||
        userMicros != userMicros.truncateToDouble() ||
        systemMicros != systemMicros.truncateToDouble()) {
      return null;
    }
    final micros = userMicros + systemMicros;
    if (micros > 9007199254740991) return null;
    return BigInt.from(micros.toInt()) * BigInt.from(1000);
  } catch (_) {
    return null;
  }
}

/// Reports delivery, refusal, or null when the platform lacks this signal.
bool? raiseProcessSignal(WASIProcessSignal signal) {
  final hostSignal = switch (signal) {
    WASIProcessSignal.pwr => null,
    WASIProcessSignal.interrupt => 'SIGINT',
    _ => 'SIG${signal.name.toUpperCase()}',
  };
  if (hostSignal == null) return null;
  final process = nodeProcess;
  final pid = process?.getProperty<JSNumber?>('pid'.toJS);
  if (process == null || pid == null) {
    return null;
  }
  try {
    final raised = process.callMethodVarArgs<JSBoolean>('kill'.toJS, [
      pid,
      hostSignal.toJS,
    ]);
    return raised.toDart;
  } catch (_) {
    return null;
  }
}

String _decodeUtf8(List<int> bytes) => utf8.decode(bytes, allowMalformed: true);

/// Sends a byte chunk to the selected host output.
void writeStdio(Uint8List bytes, {required bool stderr}) {
  if (!_writeNodeStdio(stderr, bytes)) _writeConsoleStdio(stderr, bytes);
}

bool _writeNodeStdio(bool stderr, Uint8List bytes) {
  final process = nodeProcess;
  if (process == null) {
    return false;
  }
  final streamName = stderr ? 'stderr' : 'stdout';
  final stream = process.getProperty<JSObject?>(streamName.toJS);
  if (stream == null) {
    return false;
  }

  try {
    stream.callMethodVarArgs<JSAny?>('write'.toJS, [bytes.toJS]);
    return true;
  } catch (_) {
    try {
      stream.callMethodVarArgs<JSAny?>('write'.toJS, [_decodeUtf8(bytes).toJS]);
      return true;
    } catch (_) {
      return false;
    }
  }
}

void _writeConsoleStdio(bool stderr, List<int> bytes) {
  final console = globalContext.getProperty<JSObject?>('console'.toJS);
  if (console == null) {
    return;
  }
  final method = stderr ? 'error' : 'log';
  try {
    console.callMethodVarArgs<JSAny?>(method.toJS, [_decodeUtf8(bytes).toJS]);
  } catch (_) {
    // Browsers without a console method should still report fd_write success.
  }
}
