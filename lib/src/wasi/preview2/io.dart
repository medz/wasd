import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../../component/model.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/sockets.dart';
import '../component/values.dart' as wit;
import 'poll.dart';

/// Host-owned WASI 0.2 `wasi:io/error.error` value.
final class WASIPreview2IoError {
  /// Creates an I/O error with a human-readable debug string.
  const WASIPreview2IoError(this.debugString);

  /// Human-readable diagnostic text.
  final String debugString;
}

/// WASI 0.2 `wasi:io/error` host imports.
final class WASIPreview2IoErrorHost {
  /// Creates an error host backed by [table] or a new component table.
  WASIPreview2IoErrorHost({ComponentResourceTable? table})
    : table = table ?? ComponentResourceTable();

  /// Component resource table that owns error handles.
  final ComponentResourceTable table;

  late final ComponentResourceType<WASIPreview2IoError> _errorType = table
      .defineType<WASIPreview2IoError>('wasi:io/error@0.2.0.error');

  /// Standard `wasi:io/error@0.2.0` import callbacks.
  late final Map<String, WitAdapterCallback> imports =
      Map<String, WitAdapterCallback>.unmodifiable({
        'wasi:io/error@0.2.0.error.to-debug-string': (args) =>
            _debugString(wit.handle(args.single)),
      });

  /// Inserts [error] and returns an owned component handle.
  int insert(WASIPreview2IoError error) {
    return table.insert<WASIPreview2IoError>(_errorType, error);
  }

  /// Returns the debug string for an owned error [handle].
  String debugString(int handle) {
    return _debugString(handle);
  }

  String _debugString(int handle) {
    return table.borrow<WASIPreview2IoError, String>(
      _errorType,
      handle,
      (error) => error.debugString,
    );
  }
}

/// Creates a demand-driven file stream without buffering the remaining file.
WASIPreview2InputStream fileInputStream(
  Uint8List? Function(int length) read,
  void Function() release,
) => WASIPreview2InputStream()
  .._fileReader = read
  .._release = release;

/// Forwards output to a sink with no additional capture buffer.
WASIPreview2OutputStream forwardOutput(
  FutureOr<String?> Function(Uint8List bytes) write, [
  void Function()? release,
]) => WASIPreview2OutputStream._forward(write).._release = release;

/// Host-owned WASI 0.2 `input-stream`.
final class WASIPreview2InputStream {
  /// Creates an input byte stream.
  WASIPreview2InputStream({
    List<int> bytes = const <int>[],
    bool closed = false,
  }) : _bytes = ListQueue<int>.of(bytes),
       _closed = closed {
    if (closed) {
      _done.complete(null);
    }
  }

  Uint8List? Function(int)? _fileReader;
  void Function()? _release;
  final ListQueue<int> _bytes;
  Completer<void>? _drained;
  Completer<void>? _readable;
  final Completer<String?> _done = Completer<String?>();
  bool _closed;
  String? _failed;
  String? _completionError;

  /// Whether this stream is ready for a non-empty read or terminal state.
  bool get isReadable =>
      _fileReader != null || _bytes.isNotEmpty || _closed || _failed != null;

  /// Completes with null on clean end-of-stream or the terminal error text.
  Future<String?> get done => _done.future;

  /// Whether the stream source has completed.
  bool get isDone => _done.isCompleted;

  /// Terminal source error, when [isDone] completed unsuccessfully.
  String? get completionError => _completionError;

  /// Appends bytes and wakes pending blocking readers.
  void append(List<int> bytes) {
    if (_closed) {
      throw StateError('Cannot append to a closed WASI input-stream.');
    }
    if (_failed != null) {
      throw StateError('Cannot append to a failed WASI input-stream.');
    }
    if (bytes.isEmpty) {
      return;
    }
    _bytes.addAll(bytes);
    _notifyReadable();
  }

  /// Closes this stream.
  void close() {
    if (_closed || _failed != null) {
      return;
    }
    _closed = true;
    _done.complete(null);
    _notifyReadable();
  }

  /// Fails this stream with [debugString].
  void fail(String debugString) {
    if (_closed || _failed != null) {
      return;
    }
    _failed = debugString;
    _completionError = debugString;
    _done.complete(debugString);
    _notifyReadable();
  }

  Future<void> _waitReadable() =>
      isReadable ? Future.value() : (_readable ??= Completer<void>()).future;

  Future<void> _accept(List<int> bytes) {
    if (bytes.isEmpty) return Future.value();
    append(bytes);
    return (_drained = Completer<void>()).future;
  }

  void _discard() {
    _bytes.clear();
    _drained?.complete();
    _drained = null;
  }

  _StreamOutcome<List<int>> _read(BigInt maxLength) {
    if (_failed case final error?) {
      _failed = null;
      _closed = true;
      _discard();
      return _StreamOutcome<List<int>>.failed(error);
    }
    final reader = _fileReader;
    if (reader != null && !_closed) {
      if (maxLength == BigInt.zero) {
        return _StreamOutcome<List<int>>.ok(const []);
      }
      final bytes = reader(_boundedLength(maxLength, 65536));
      if (bytes == null) {
        _closed = true;
        _completionError = 'File read failed.';
        _done.complete(_completionError);
        return _StreamOutcome<List<int>>.failed(_completionError!);
      }
      if (bytes.isNotEmpty) return _StreamOutcome<List<int>>.ok(bytes);
      close();
    }
    if (_bytes.isEmpty && _closed) {
      return _StreamOutcome<List<int>>.closed();
    }
    final length = _boundedLength(maxLength, _bytes.length);
    if (length == 0) {
      return _StreamOutcome<List<int>>.ok(const <int>[]);
    }
    final chunk = Uint8List(length);
    for (var i = 0; i < length; i++) {
      chunk[i] = _bytes.removeFirst();
    }
    if (_bytes.isEmpty) {
      _drained?.complete();
      _drained = null;
    }
    return _StreamOutcome<List<int>>.ok(chunk);
  }

  _StreamOutcome<BigInt> _skip(BigInt maxLength) {
    final readResult = _read(maxLength);
    if (!readResult.isOk) {
      return _StreamOutcome<BigInt>.error(readResult.error!);
    }
    return _StreamOutcome<BigInt>.ok(BigInt.from(readResult.value!.length));
  }

  void _notifyReadable() {
    _readable?.complete();
    _readable = null;
  }
}

/// An HTTP reader has exclusive use of the stream until the body is finished.
/// Dropping an unfinished body abandons the transfer. Finishing it drains the
/// transport without buffering more body data while trailers are outstanding.
final class HttpInput {
  /// Pollable view of the current chunk.
  final stream = WASIPreview2InputStream();
  bool _skip = false;

  /// Backpressure applies only while the guest can still read the body.
  Future<void> accept(List<int> chunk) =>
      _skip ? Future.value() : stream._accept(chunk);

  /// Releases a pending write, including when the stream was never taken.
  void discard() {
    _skip = true;
    stream._discard();
  }
}

/// Maps a TCP byte transport to the pollable streams owned by a single socket.
final class TcpStreams {
  /// Receives one chunk at a time and never stores a copy of output bytes.
  TcpStreams(this.connection) {
    output = WASIPreview2OutputStream._forward((bytes) {
      final result = connection.write(bytes);
      return result is Future<WASISocketResult<void>>
          ? result.then((value) => value.errorCode)
          : result.errorCode;
    });
  }

  /// Starts byte delivery after both child handles are installed.
  void start() => unawaited(_receive());

  /// Transport shared by these streams and their socket options.
  final WASITcpConnection connection;

  /// A new chunk is requested only after the reader drains the previous one.
  final input = WASIPreview2InputStream();

  /// Pending writes suppress check-write permits.
  late final WASIPreview2OutputStream output;
  bool _receiveClosed = false;
  bool _sendClosed = false;

  Future<void> _receive() async {
    try {
      final result = await connection.receive(input._accept);
      if (result.isOk) {
        input.close();
      } else {
        input.fail(result.errorCode!);
      }
    } on Object catch (error) {
      input.fail(error.toString());
    }
  }

  /// Ends the selected directions. Repeating a shutdown has no effect.
  void shutdown(String direction) {
    if (direction != 'send' && !_receiveClosed) {
      _receiveClosed = true;
      input._discard();
      input.close();
      connection.closeReceive();
    }
    if (direction != 'receive' && !_sendClosed) {
      _sendClosed = true;
      output.close();
      unawaited(_finishSend());
    }
  }

  Future<void> _finishSend() async {
    final pending = output._pending;
    if (pending != null) await pending;
    // Shutdown is synchronous. The stream is closed before flushing the sink.
    await connection.finishSend();
  }

  /// Unblocks a pending receiver and releases its transport.
  void close() {
    input._discard();
    input.close();
    output.close();
    connection.close();
  }
}

/// Host-owned WASI 0.2 `output-stream`.
final class WASIPreview2OutputStream {
  /// Creates an output byte stream.
  WASIPreview2OutputStream({
    int maxWriteSize = 65536,
    String? Function(Uint8List bytes)? onWrite,
  }) : _maxWriteSize = _validMaxWriteSize(maxWriteSize),
       _onWrite = onWrite,
       _bytes = [];

  WASIPreview2OutputStream._forward(this._onWrite)
    : _maxWriteSize = 65536,
      _bytes = null;

  void Function()? _release;
  final int _maxWriteSize;
  final FutureOr<String?> Function(Uint8List bytes)? _onWrite;
  Future<void>? _pending;
  final List<int>? _bytes;
  bool _closed = false;
  String? _failed;
  int? _writePermit;

  /// Captured bytes. Forwarding streams do not retain a copy.
  List<int> get bytes =>
      _bytes == null ? const [] : List<int>.unmodifiable(_bytes);

  /// Whether this stream is ready to accept writes or report terminal state.
  bool get isWritable => _failed != null || _closed || _pending == null;

  /// Closes this stream.
  void close() {
    if (_closed || _failed != null) {
      return;
    }
    _closed = true;
    _writePermit = null;
  }

  /// Fails this stream with [debugString].
  void fail(String debugString) {
    if (_closed || _failed != null) {
      return;
    }
    _failed = debugString;
    _writePermit = null;
  }

  _StreamOutcome<BigInt> _checkWrite() {
    final failure = _terminalFailure();
    if (failure != null) {
      return _StreamOutcome<BigInt>.error(failure);
    }
    final available = _pending == null ? _maxWriteSize : 0;
    _writePermit = available;
    return _StreamOutcome<BigInt>.ok(BigInt.from(available));
  }

  _StreamOutcome<void> _write(List<int> bytes) {
    final failure = _terminalFailure();
    if (failure != null) {
      return _StreamOutcome<void>.error(failure);
    }
    final permit = _writePermit;
    if (permit == null || bytes.length > permit) {
      throw StateError(
        'WASI output-stream write exceeded the last check-write permit.',
      );
    }
    _writePermit = null;
    if (bytes.isEmpty) return _StreamOutcome<void>.ok(null);
    final writeError = _onWrite?.call(
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
    );
    if (writeError is Future<String?>) {
      _pending = _finishWrite(writeError);
    } else if (writeError != null) {
      _closed = true;
      return _StreamOutcome<void>.failed(writeError);
    }
    _bytes?.addAll(bytes);
    return _StreamOutcome<void>.ok(null);
  }

  _StreamOutcome<void> _writeZeroes(BigInt length) {
    final failure = _terminalFailure();
    if (failure != null) {
      return _StreamOutcome<void>.error(failure);
    }
    final permit = _writePermit;
    if (permit == null || length > BigInt.from(permit)) {
      throw StateError(
        'WASI output-stream write-zeroes exceeded the last check-write permit.',
      );
    }
    return _write(List<int>.filled(length.toInt(), 0));
  }

  _StreamOutcome<void> _flush() {
    final failure = _terminalFailure();
    return failure == null
        ? _StreamOutcome<void>.ok(null)
        : _StreamOutcome<void>.error(failure);
  }

  Future<void> _finishWrite(Future<String?> pending) async {
    try {
      final error = await pending;
      if (error != null) fail(error);
    } on Object catch (error) {
      fail(error.toString());
    } finally {
      _pending = null;
    }
  }

  Future<void> _waitWritable() => isWritable ? Future.value() : _pending!;

  _StreamFailure? _terminalFailure() {
    if (_failed case final error?) {
      _failed = null;
      _closed = true;
      _writePermit = null;
      return _StreamFailure.lastOperationFailed(error);
    }
    if (_closed) {
      return const _StreamFailure.closed();
    }
    return null;
  }
}

/// All Preview2 interfaces sharing streams use the same poll and error handles.
WASIPreview2StreamsHost resolveStreamsHost(
  WASIPreview2StreamsHost? streams,
  ComponentResourceTable? table, [
  WASIPreview2PollHost? poll,
  WASIPreview2IoErrorHost? errors,
]) {
  if (streams == null) {
    return WASIPreview2StreamsHost(
      table: table,
      pollHost: poll,
      errorHost: errors,
    );
  }
  if (table != null && !identical(table, streams.table)) {
    throw ArgumentError.value(
      table,
      'table',
      'must match the stream resource table',
    );
  }
  if (poll != null && !identical(poll, streams.pollHost)) {
    throw ArgumentError.value(
      poll,
      'pollHost',
      'must match the stream poll host',
    );
  }
  if (errors != null && !identical(errors, streams.errorHost)) {
    throw ArgumentError.value(
      errors,
      'errorHost',
      'must match the stream error host',
    );
  }
  return streams;
}

/// WASI 0.2 `wasi:io/streams` host imports.
final class WASIPreview2StreamsHost {
  /// Creates a streams host backed by [table] or shared host tables.
  factory WASIPreview2StreamsHost({
    ComponentResourceTable? table,
    WASIPreview2PollHost? pollHost,
    WASIPreview2IoErrorHost? errorHost,
  }) {
    final resolvedTable =
        table ??
        pollHost?.table ??
        errorHost?.table ??
        ComponentResourceTable();
    if (pollHost != null && !identical(resolvedTable, pollHost.table)) {
      throw ArgumentError.value(
        pollHost,
        'pollHost',
        'must use the same component resource table as streams',
      );
    }
    if (errorHost != null && !identical(resolvedTable, errorHost.table)) {
      throw ArgumentError.value(
        errorHost,
        'errorHost',
        'must use the same component resource table as streams',
      );
    }
    return WASIPreview2StreamsHost._(
      table: resolvedTable,
      pollHost: pollHost ?? WASIPreview2PollHost(table: resolvedTable),
      errorHost: errorHost ?? WASIPreview2IoErrorHost(table: resolvedTable),
    );
  }

  WASIPreview2StreamsHost._({
    required this.table,
    required this.pollHost,
    required this.errorHost,
  });

  /// Component resource table that owns stream handles.
  final ComponentResourceTable table;

  /// Poll host used by stream `subscribe`.
  final WASIPreview2PollHost pollHost;

  /// Error host used by `stream-error.last-operation-failed`.
  final WASIPreview2IoErrorHost errorHost;

  late final ComponentResourceType<WASIPreview2InputStream> _inputStreamType =
      table.defineType<WASIPreview2InputStream>(
        'wasi:io/streams@0.2.0.input-stream',
        onDrop: (stream) {
          final release = stream._release;
          if (release != null) {
            stream.close();
            stream._release = null;
            release();
          }
        },
      );

  late final ComponentResourceType<WASIPreview2OutputStream> _outputStreamType =
      table.defineType<WASIPreview2OutputStream>(
        'wasi:io/streams@0.2.0.output-stream',
        onDrop: (stream) {
          final release = stream._release;
          if (release != null) {
            stream.close();
            stream._release = null;
            release();
          }
        },
      );

  /// Standard `wasi:io/streams@0.2.0` import callbacks.
  late final Map<String, WitAdapterCallback>
  imports = Map<String, WitAdapterCallback>.unmodifiable({
    'wasi:io/streams@0.2.0.input-stream.read': (args) =>
        _read(wit.handle(args[0]), wit.u64(args[1]), blocking: false),
    'wasi:io/streams@0.2.0.input-stream.blocking-read': (args) =>
        _read(wit.handle(args[0]), wit.u64(args[1]), blocking: true),
    'wasi:io/streams@0.2.0.input-stream.skip': (args) =>
        _skip(wit.handle(args[0]), wit.u64(args[1]), blocking: false),
    'wasi:io/streams@0.2.0.input-stream.blocking-skip': (args) =>
        _skip(wit.handle(args[0]), wit.u64(args[1]), blocking: true),
    'wasi:io/streams@0.2.0.input-stream.subscribe': (args) =>
        _subscribeInput(wit.handle(args.single)),
    'wasi:io/streams@0.2.0.output-stream.check-write': (args) =>
        _checkWrite(wit.handle(args.single)),
    'wasi:io/streams@0.2.0.output-stream.write': (args) =>
        _write(wit.handle(args[0]), wit.u8ListFromData(args[1])),
    'wasi:io/streams@0.2.0.output-stream.blocking-write-and-flush': (args) =>
        _blockingWriteAndFlush(
          wit.handle(args[0]),
          wit.u8ListFromData(args[1]),
        ),
    'wasi:io/streams@0.2.0.output-stream.flush': (args) =>
        _flush(wit.handle(args.single)),
    'wasi:io/streams@0.2.0.output-stream.blocking-flush': (args) =>
        _blockingWriteAndFlush(wit.handle(args.single), const []),
    'wasi:io/streams@0.2.0.output-stream.subscribe': (args) =>
        _subscribeOutput(wit.handle(args.single)),
    'wasi:io/streams@0.2.0.output-stream.write-zeroes': (args) =>
        _writeZeroes(wit.handle(args[0]), wit.u64(args[1])),
    'wasi:io/streams@0.2.0.output-stream.blocking-write-zeroes-and-flush':
        (args) =>
            _blockingWriteZeroesAndFlush(wit.handle(args[0]), wit.u64(args[1])),
    'wasi:io/streams@0.2.0.output-stream.splice': (args) =>
        _splice(wit.handle(args[0]), wit.handle(args[1]), wit.u64(args[2])),
    'wasi:io/streams@0.2.0.output-stream.blocking-splice': (args) =>
        _blockingSplice(
          wit.handle(args[0]),
          wit.handle(args[1]),
          wit.u64(args[2]),
        ),
  });

  /// Inserts [stream] and returns an owned input-stream handle.
  int insertInputStream(WASIPreview2InputStream stream) {
    return table.insert<WASIPreview2InputStream>(_inputStreamType, stream);
  }

  /// Inserts a host-owned input stream outside component runtime scopes.
  int insertPersistentInputStream(WASIPreview2InputStream stream) {
    return table.insertPersistent<WASIPreview2InputStream>(
      _inputStreamType,
      stream,
    );
  }

  /// Inserts [stream] and returns an owned output-stream handle.
  int insertOutputStream([WASIPreview2OutputStream? stream]) {
    return table.insert<WASIPreview2OutputStream>(
      _outputStreamType,
      stream ?? WASIPreview2OutputStream(),
    );
  }

  /// Inserts a host-owned output stream outside component runtime scopes.
  int insertPersistentOutputStream([WASIPreview2OutputStream? stream]) {
    return table.insertPersistent<WASIPreview2OutputStream>(
      _outputStreamType,
      stream ?? WASIPreview2OutputStream(),
    );
  }

  /// Returns the input stream for [handle].
  WASIPreview2InputStream inputStream(int handle) {
    return table.get<WASIPreview2InputStream>(_inputStreamType, handle);
  }

  /// Returns the output stream for [handle].
  WASIPreview2OutputStream outputStream(int handle) {
    return table.get<WASIPreview2OutputStream>(_outputStreamType, handle);
  }

  FutureOr<ComponentValueData> _read(
    int handle,
    BigInt length, {
    required bool blocking,
  }) {
    final stream = table.get<WASIPreview2InputStream>(_inputStreamType, handle);
    if (!blocking || length == BigInt.zero || stream.isReadable) {
      return _readResult(stream._read(length));
    }
    return stream._waitReadable().then(
      (_) => _readResult(stream._read(length)),
    );
  }

  FutureOr<ComponentValueData> _skip(
    int handle,
    BigInt length, {
    required bool blocking,
  }) {
    final stream = table.get<WASIPreview2InputStream>(_inputStreamType, handle);
    if (!blocking || length == BigInt.zero || stream.isReadable) {
      return _u64Result(stream._skip(length));
    }
    return stream._waitReadable().then((_) => _u64Result(stream._skip(length)));
  }

  int _subscribeInput(int handle) {
    final stream = table.get<WASIPreview2InputStream>(_inputStreamType, handle);
    final pollable = pollHost.insert(
      WASIPreview2Pollable(
        isReady: () => stream.isReadable,
        waitReady: stream._waitReadable,
      ),
    );
    table.attachChild(handle, pollable);
    return pollable;
  }

  ComponentValueData _checkWrite(int handle) {
    final stream = table.get<WASIPreview2OutputStream>(
      _outputStreamType,
      handle,
    );
    return _u64Result(stream._checkWrite());
  }

  ComponentValueData _write(int handle, List<int> bytes) {
    final stream = table.get<WASIPreview2OutputStream>(
      _outputStreamType,
      handle,
    );
    return _unitResult(stream._write(bytes));
  }

  FutureOr<ComponentValueData> _blockingWriteAndFlush(
    int handle,
    List<int> bytes,
  ) => _writeAndFlush(handle, bytes.length, bytes);

  FutureOr<ComponentValueData> _writeAndFlush(
    int handle,
    int length, [
    List<int>? bytes,
  ]) {
    if (length > 4096) {
      throw StateError('WASI blocking write exceeds 4096 bytes.');
    }
    final stream = outputStream(handle);
    var offset = 0;
    FutureOr<ComponentValueData> resume() {
      while (offset < length) {
        final permit = stream._checkWrite();
        if (!permit.isOk) return _errorResult(permit.error!);
        final count = _boundedLength(permit.value!, length - offset);
        if (count == 0) return stream._waitWritable().then((_) => resume());
        final written = stream._write(
          bytes == null
              ? Uint8List(count)
              : bytes.sublist(offset, offset + count),
        );
        if (!written.isOk) return _unitResult(written);
        offset += count;
      }
      if (!stream.isWritable) {
        return stream._waitWritable().then((_) => resume());
      }
      return _unitResult(stream._flush());
    }

    return resume();
  }

  ComponentValueData _flush(int handle) {
    final stream = table.get<WASIPreview2OutputStream>(
      _outputStreamType,
      handle,
    );
    return _unitResult(stream._flush());
  }

  int _subscribeOutput(int handle) {
    final stream = table.get<WASIPreview2OutputStream>(
      _outputStreamType,
      handle,
    );
    final pollable = pollHost.insert(
      WASIPreview2Pollable(
        isReady: () => stream.isWritable,
        waitReady: stream._waitWritable,
      ),
    );
    table.attachChild(handle, pollable);
    return pollable;
  }

  ComponentValueData _writeZeroes(int handle, BigInt length) {
    final stream = table.get<WASIPreview2OutputStream>(
      _outputStreamType,
      handle,
    );
    return _unitResult(stream._writeZeroes(length));
  }

  FutureOr<ComponentValueData> _blockingWriteZeroesAndFlush(
    int handle,
    BigInt length,
  ) => _writeAndFlush(handle, length.toInt());

  ComponentValueData _splice(int outputHandle, int inputHandle, BigInt len) {
    final output = table.get<WASIPreview2OutputStream>(
      _outputStreamType,
      outputHandle,
    );
    final input = table.get<WASIPreview2InputStream>(
      _inputStreamType,
      inputHandle,
    );
    final permit = output._checkWrite();
    if (!permit.isOk) {
      return _u64Result(_StreamOutcome<BigInt>.error(permit.error!));
    }
    final maxRead = permit.value! < len ? permit.value! : len;
    final read = input._read(maxRead);
    if (!read.isOk) {
      output._writePermit = null;
      return _u64Result(_StreamOutcome<BigInt>.error(read.error!));
    }
    final written = output._write(read.value!);
    if (!written.isOk) {
      return _u64Result(_StreamOutcome<BigInt>.error(written.error!));
    }
    return _u64Result(
      _StreamOutcome<BigInt>.ok(BigInt.from(read.value!.length)),
    );
  }

  FutureOr<ComponentValueData> _blockingSplice(
    int outputHandle,
    int inputHandle,
    BigInt len,
  ) {
    final input = table.get<WASIPreview2InputStream>(
      _inputStreamType,
      inputHandle,
    );
    final output = outputStream(outputHandle);
    FutureOr<ComponentValueData> resume() {
      if (!output.isWritable) {
        return output._waitWritable().then((_) => resume());
      }
      if (!input.isReadable && len > BigInt.zero) {
        return input._waitReadable().then((_) => resume());
      }
      return _splice(outputHandle, inputHandle, len);
    }

    return resume();
  }

  ComponentValueData _readResult(_StreamOutcome<List<int>> outcome) {
    if (!outcome.isOk) {
      return _errorResult(outcome.error!);
    }
    return wit.ok(wit.u8ListData(outcome.value!));
  }

  ComponentValueData _u64Result(_StreamOutcome<BigInt> outcome) {
    if (!outcome.isOk) {
      return _errorResult(outcome.error!);
    }
    return wit.ok(wit.integerData(outcome.value!));
  }

  ComponentValueData _unitResult(_StreamOutcome<void> outcome) {
    return outcome.isOk ? wit.ok() : _errorResult(outcome.error!);
  }

  ComponentValueData _errorResult(_StreamFailure error) {
    return wit.result(false, _streamError(error));
  }

  ComponentValueData _streamError(_StreamFailure error) {
    if (error.isClosed) {
      return wit.variant('closed', 1);
    }
    final handle = errorHost.insert(WASIPreview2IoError(error.debugString));
    return wit.variant('last-operation-failed', 0, wit.integerData(handle));
  }
}

final class _StreamOutcome<T> {
  const _StreamOutcome._(this.value, this.error);

  factory _StreamOutcome.ok(T value) => _StreamOutcome<T>._(value, null);

  factory _StreamOutcome.error(_StreamFailure error) =>
      _StreamOutcome<T>._(null, error);

  factory _StreamOutcome.closed() =>
      _StreamOutcome<T>.error(const _StreamFailure.closed());

  factory _StreamOutcome.failed(String debugString) =>
      _StreamOutcome<T>.error(_StreamFailure.lastOperationFailed(debugString));

  final T? value;
  final _StreamFailure? error;

  bool get isOk => error == null;
}

final class _StreamFailure {
  const _StreamFailure.closed()
    : isClosed = true,
      debugString = 'stream closed';

  const _StreamFailure.lastOperationFailed(this.debugString) : isClosed = false;

  final bool isClosed;
  final String debugString;
}

int _boundedLength(BigInt value, int available) {
  if (value <= BigInt.zero || available <= 0) {
    return 0;
  }
  final max = BigInt.from(available);
  return (value < max ? value : max).toInt();
}

int _validMaxWriteSize(int value) {
  if (value <= 0) {
    throw ArgumentError.value(value, 'maxWriteSize', 'must be positive');
  }
  return value;
}

/// Canonical resource identity for the Preview2 error binding.
extension WASIPreview2IoErrorResourceTypes on WASIPreview2IoErrorHost {
  /// Returns the actual nominal type owned by this host.
  ComponentResourceType<Object>? canonicalResourceType(String resourceName) =>
      switch (resourceName) {
        'error' => _errorType,
        _ => null,
      };
}

/// Internal canonical ABI access to this host's resource identities.
extension WASIPreview2StreamsResourceTypes on WASIPreview2StreamsHost {
  /// Returns the actual nominal type owned by this host.
  ComponentResourceType<Object>? canonicalResourceType(String resourceName) =>
      switch (resourceName) {
        'input-stream' => _inputStreamType,
        'output-stream' => _outputStreamType,
        _ => null,
      };
}
