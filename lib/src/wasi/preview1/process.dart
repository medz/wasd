import 'dart:typed_data';

/// Handles a WASI Preview1 `proc_raise` signal.
///
/// The handler takes precedence over system delivery. Returning normally
/// reports success to the guest.
typedef WASIProcRaiseHandler = void Function(WASIProcessSignal signal);

/// Receives a byte chunk written by a WASI Preview1 stdout or stderr stream.
///
/// Output sinks run synchronously as part of `fd_write`. Each invocation
/// receives bytes detached from the guest's linear memory.
typedef WASIOutputSink = void Function(Uint8List bytes);

/// WASI Preview1 process signal values.
enum WASIProcessSignal {
  /// Reserved no-signal value.
  none(0),

  /// Hangup signal.
  hup(1),

  /// Interrupt signal.
  interrupt(2),

  /// Terminal quit signal.
  quit(3),

  /// Illegal instruction signal.
  ill(4),

  /// Trace or breakpoint trap signal.
  trap(5),

  /// Process abort signal.
  abrt(6),

  /// Bus error signal.
  bus(7),

  /// Floating point exception signal.
  fpe(8),

  /// Kill signal.
  kill(9),

  /// User-defined signal 1.
  usr1(10),

  /// Invalid memory reference signal.
  segv(11),

  /// User-defined signal 2.
  usr2(12),

  /// Broken pipe signal.
  pipe(13),

  /// Alarm clock signal.
  alrm(14),

  /// Termination signal.
  term(15),

  /// Child process state-change signal.
  chld(16),

  /// Continue signal.
  cont(17),

  /// Stop signal.
  stop(18),

  /// Terminal stop signal.
  tstp(19),

  /// Background read attempted signal.
  ttin(20),

  /// Background write attempted signal.
  ttou(21),

  /// Urgent socket data signal.
  urg(22),

  /// CPU time limit exceeded signal.
  xcpu(23),

  /// File size limit exceeded signal.
  xfsz(24),

  /// Virtual timer expired signal.
  vtalrm(25),

  /// Profiling timer expired signal.
  prof(26),

  /// Window size changed signal.
  winch(27),

  /// Pollable event signal.
  poll(28),

  /// Power failure signal.
  pwr(29),

  /// Bad system call signal.
  sys(30);

  const WASIProcessSignal(this.code);

  /// The WASI Preview1 integer code for this signal.
  final int code;

  /// Returns the signal for a WASI Preview1 integer [code].
  static WASIProcessSignal? fromPreview1Code(int code) {
    if (code < 0 || code >= values.length) {
      return null;
    }
    final signal = values[code];
    return signal.code == code ? signal : null;
  }
}
