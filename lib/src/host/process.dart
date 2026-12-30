/// Handles a guest request to raise a process signal.
///
/// The handler takes precedence over system delivery. Returning normally
/// reports success to the guest.
typedef WASIProcRaiseHandler = void Function(WASIProcessSignal signal);

/// Signals available to a guest in ABI order.
enum WASIProcessSignal {
  /// Hangup signal.
  hup,

  /// Interrupt signal.
  interrupt,

  /// Terminal quit signal.
  quit,

  /// Illegal instruction signal.
  ill,

  /// Trace or breakpoint trap signal.
  trap,

  /// Process abort signal.
  abrt,

  /// Bus error signal.
  bus,

  /// Floating point exception signal.
  fpe,

  /// Kill signal.
  kill,

  /// User-defined signal 1.
  usr1,

  /// Invalid memory reference signal.
  segv,

  /// User-defined signal 2.
  usr2,

  /// Broken pipe signal.
  pipe,

  /// Alarm clock signal.
  alrm,

  /// Termination signal.
  term,

  /// Child process state-change signal.
  chld,

  /// Continue signal.
  cont,

  /// Stop signal.
  stop,

  /// Terminal stop signal.
  tstp,

  /// Background read attempted signal.
  ttin,

  /// Background write attempted signal.
  ttou,

  /// Urgent socket data signal.
  urg,

  /// CPU time limit exceeded signal.
  xcpu,

  /// File size limit exceeded signal.
  xfsz,

  /// Virtual timer expired signal.
  vtalrm,

  /// Profiling timer expired signal.
  prof,

  /// Window size changed signal.
  winch,

  /// Pollable event signal.
  poll,

  /// Power failure signal.
  pwr,

  /// Bad system call signal.
  sys,
}
