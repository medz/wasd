/// Runtime-local monotonic time and system time, independent of guest ABI.
final class HostClocks {
  final _watch = Stopwatch()..start();

  /// Time units shared by the native and portable clock adapters.
  static const nanosPerMicrosecond = 1000;

  /// System time since the Unix epoch, before conversion to guest units.
  static int get epochMicros => DateTime.now().microsecondsSinceEpoch;

  /// Elapsed nanoseconds in the host's local epoch.
  int get elapsedNanos => _watch.elapsedMicroseconds * nanosPerMicrosecond;

  /// Component clocks cross the u64 boundary without narrowing.
  BigInt get now => BigInt.from(_watch.elapsedMicroseconds) * resolution;

  /// Resolution of the host readings in nanoseconds.
  static final resolution = BigInt.from(nanosPerMicrosecond);

  /// An absolute point in this clock's monotonic time domain.
  HostDeadline at(BigInt mark) => HostDeadline._(this, mark);

  /// A deadline relative to the current reading.
  HostDeadline after(BigInt duration) => at(now + duration);
}

/// A passive deadline. Each wait owns the timer it creates.
final class HostDeadline {
  HostDeadline._(this._clock, this._mark);

  final HostClocks _clock;
  final BigInt _mark;
  static final _nanosPerMillisecond = BigInt.from(1000000);
  static final _day = BigInt.from(Duration.millisecondsPerDay);

  /// Whether the clock has reached the requested instant.
  bool get isReady => _clock.now >= _mark;

  /// Round up to a timer tick and bound long waits before converting to int.
  Duration get nextDelay {
    final remaining = _mark - _clock.now;
    if (remaining <= BigInt.zero) return Duration.zero;
    final ms =
        (remaining + _nanosPerMillisecond - BigInt.one) ~/ _nanosPerMillisecond;
    return Duration(milliseconds: (ms > _day ? _day : ms).toInt());
  }

  /// Recheck the deadline after each timer, including early wake-ups.
  Future<void> wait() async {
    for (var delay = nextDelay; delay > Duration.zero; delay = nextDelay) {
      await Future<void>.delayed(delay);
    }
  }
}
