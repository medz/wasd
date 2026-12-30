import 'dart:ffi' as ffi;
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../process.dart';
import 'stat.dart' show posixLibC;

/// Sends a byte chunk to the selected host output.
void writeStdio(Uint8List bytes, {required bool stderr}) =>
    (stderr ? io.stderr : io.stdout).add(bytes);

/// Whether host call diagnostics are enabled.
final bool traceSyscalls =
    const bool.fromEnvironment('WASI_TRACE') ||
    _isTruthyEnv(io.Platform.environment['WASI_TRACE']);

/// Writes a diagnostic to the host log.
void trace(String message) => io.stderr.writeln(message);

/// Whether the current host thread could synchronously wait.
bool sleepForNanos(int nanos) {
  io.sleep(Duration(microseconds: (nanos / 1000).ceil()));
  return true;
}

/// Elapsed CPU time for this process or its current thread.
BigInt? cpuClockNanos({required bool thread}) {
  final value = _nativeCpuClockNanos(thread, resolution: false);
  return value == null ? null : BigInt.from(value);
}

/// Minimum CPU clock increment, in nanoseconds, if available.
int? cpuClockResolution({required bool thread}) =>
    _nativeCpuClockNanos(thread, resolution: true);

/// Reports delivery, refusal, or null when the platform lacks this signal.
bool? raiseProcessSignal(WASIProcessSignal signal) {
  final hostSignal = _hostProcessSignalFor(signal);
  if (hostSignal == null) {
    return null;
  }
  try {
    return io.Process.killPid(io.pid, hostSignal);
  } on UnsupportedError {
    return null;
  } on ArgumentError {
    return false;
  }
}

io.ProcessSignal? _hostProcessSignalFor(WASIProcessSignal signal) =>
    switch (signal) {
      WASIProcessSignal.hup => io.ProcessSignal.sighup,
      WASIProcessSignal.interrupt => io.ProcessSignal.sigint,
      WASIProcessSignal.quit => io.ProcessSignal.sigquit,
      WASIProcessSignal.ill => io.ProcessSignal.sigill,
      WASIProcessSignal.trap => io.ProcessSignal.sigtrap,
      WASIProcessSignal.abrt => io.ProcessSignal.sigabrt,
      WASIProcessSignal.bus => io.ProcessSignal.sigbus,
      WASIProcessSignal.fpe => io.ProcessSignal.sigfpe,
      WASIProcessSignal.kill => io.ProcessSignal.sigkill,
      WASIProcessSignal.usr1 => io.ProcessSignal.sigusr1,
      WASIProcessSignal.segv => io.ProcessSignal.sigsegv,
      WASIProcessSignal.usr2 => io.ProcessSignal.sigusr2,
      WASIProcessSignal.pipe => io.ProcessSignal.sigpipe,
      WASIProcessSignal.alrm => io.ProcessSignal.sigalrm,
      WASIProcessSignal.term => io.ProcessSignal.sigterm,
      WASIProcessSignal.chld => io.ProcessSignal.sigchld,
      WASIProcessSignal.cont => io.ProcessSignal.sigcont,
      WASIProcessSignal.stop => io.ProcessSignal.sigstop,
      WASIProcessSignal.tstp => io.ProcessSignal.sigtstp,
      WASIProcessSignal.ttin => io.ProcessSignal.sigttin,
      WASIProcessSignal.ttou => io.ProcessSignal.sigttou,
      WASIProcessSignal.urg => io.ProcessSignal.sigurg,
      WASIProcessSignal.xcpu => io.ProcessSignal.sigxcpu,
      WASIProcessSignal.xfsz => io.ProcessSignal.sigxfsz,
      WASIProcessSignal.vtalrm => io.ProcessSignal.sigvtalrm,
      WASIProcessSignal.prof => io.ProcessSignal.sigprof,
      WASIProcessSignal.winch => io.ProcessSignal.sigwinch,
      WASIProcessSignal.poll => io.ProcessSignal.sigpoll,
      WASIProcessSignal.pwr => null,
      WASIProcessSignal.sys => io.ProcessSignal.sigsys,
    };

typedef _PosixClockNative =
    ffi.Int32 Function(ffi.Int32, ffi.Pointer<_NativeTimespec>);
typedef _PosixClockDart = int Function(int, ffi.Pointer<_NativeTimespec>);
_PosixClockDart? _cachedClockGettime;
_PosixClockDart? _cachedClockGetres;

int? _nativeCpuClockNanos(bool thread, {required bool resolution}) {
  if ((!io.Platform.isLinux && !io.Platform.isMacOS) ||
      ffi.sizeOf<ffi.IntPtr>() != 8) {
    return null;
  }
  final nativeId = io.Platform.isMacOS ? (thread ? 16 : 12) : (thread ? 3 : 2);
  final _PosixClockDart read;
  try {
    read = resolution
        ? _cachedClockGetres ??= posixLibC
              .lookupFunction<_PosixClockNative, _PosixClockDart>(
                'clock_getres',
              )
        : _cachedClockGettime ??= posixLibC
              .lookupFunction<_PosixClockNative, _PosixClockDart>(
                'clock_gettime',
              );
  } catch (_) {
    return null;
  }
  final output = calloc<_NativeTimespec>();
  try {
    if (read(nativeId, output) != 0) return null;
    final seconds = output.ref.tvSec;
    final nanos = output.ref.tvNsec;
    if (seconds < 0 || nanos < 0 || nanos >= _nanosPerSecond) return null;
    final value = seconds * _nanosPerSecond + nanos;
    return resolution && value == 0 ? null : value;
  } finally {
    calloc.free(output);
  }
}

final class _NativeTimespec extends ffi.Struct {
  @ffi.Int64()
  external int tvSec;

  @ffi.Int64()
  external int tvNsec;
}

const int _nanosPerSecond = 1000000000;

bool _isTruthyEnv(String? value) {
  if (value == null) {
    return false;
  }
  final normalized = value.trim().toLowerCase();
  return normalized == '1' || normalized == 'true' || normalized == 'yes';
}
