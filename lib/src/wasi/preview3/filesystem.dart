import 'dart:async';
import 'dart:typed_data';

import '../../component/model.dart';
import '../../component/async_values.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/filesystem.dart';
import '../component/filesystem.dart';

/// WASI 0.3 `wasi:filesystem` host imports.
base class WASIPreview3FilesystemHost {
  /// Creates a filesystem host with preopened guest directories.
  WASIPreview3FilesystemHost({
    Map<String, WASIFilesystemDirectory> preopens =
        const <String, WASIFilesystemDirectory>{},
    WASIComponentResourceTable? table,
  }) : _bindings = FilesystemBindings.preview3(
         table ?? WASIComponentResourceTable(),
         preopens,
       );

  final FilesystemBindings _bindings;

  /// Resource table that owns the descriptor handles.
  WASIComponentResourceTable get table => _bindings.table;

  final _appendTails = <Object, Future<void>>{};

  /// Import callbacks keyed by canonical WIT adapter names.
  late final Map<String, WASIComponentWitAdapterCallback> imports =
      Map<String, WASIComponentWitAdapterCallback>.unmodifiable({
        ..._bindings.imports,
        'wasi:filesystem/types@0.3.0.descriptor.read-via-stream': (args) =>
            _readViaStream(handle(args[0]), u64(args[1])),
        'wasi:filesystem/types@0.3.0.descriptor.write-via-stream': (args) =>
            _writeViaStream(handle(args[0]), args[1], u64(args[2])),
        'wasi:filesystem/types@0.3.0.descriptor.append-via-stream': (args) =>
            _appendViaStream(handle(args[0]), args[1]),
        'wasi:filesystem/types@0.3.0.descriptor.read-directory': (args) =>
            _readDirectory(handle(args[0])),
      });

  List<Object?> _readViaStream(int handle, BigInt offset) {
    final stream = WASIComponentStream<int>(
      'filesystem-read-$handle',
      maxBufferedElements: _fileStreamBufferSize,
    );
    final result = WASIComponentFuture<WasmComponentValueData>(
      'filesystem-read-result-$handle',
    );
    if (offset < BigInt.zero) {
      stream.writable.close();
      result.writable.complete(
        _bindings.errorResult(WASIFilesystemError.invalid),
      );
      return <Object?>[stream, result];
    }
    final descriptor = _bindings.lookup(handle);
    final error = _bindings.readableDescriptorError(descriptor);
    if (error != null) {
      stream.writable.close();
      result.writable.complete(_bindings.errorResult(error));
      return <Object?>[stream, result];
    }
    unawaited(
      table.borrowAsync<FilesystemDescriptor, void>(
        _bindings.descriptorType,
        handle,
        (descriptor) => _produceFileRead(descriptor, offset, stream, result),
      ),
    );
    return <Object?>[stream, result];
  }

  Future<void> _produceFileRead(
    FilesystemDescriptor descriptor,
    BigInt initialOffset,
    WASIComponentStream<int> stream,
    WASIComponentFuture<WasmComponentValueData> result,
  ) async {
    var offset = initialOffset;
    try {
      while (offset < descriptor.currentSize) {
        final bytes = descriptor.read(offset, _fileStreamChunkSize);
        if (bytes.isEmpty) {
          break;
        }
        var written = 0;
        while (written < bytes.length) {
          final count = await stream.writable.writeWhenAvailable(
            bytes.sublist(written),
          );
          if (count <= 0) {
            throw StateError('filesystem read stream made no progress');
          }
          written += count;
        }
        offset += BigInt.from(bytes.length);
      }
      if (!stream.writable.isClosed) {
        stream.writable.close();
      }
      _completeWriteResult(result, ok());
    } catch (_) {
      if (!stream.writable.isClosed) {
        stream.writable.close();
      }
      _completeWriteResult(
        result,
        stream.readable.isDropped || stream.readable.isCancelled
            ? ok()
            : _bindings.errorResult(WASIFilesystemError.io),
      );
    }
  }

  WASIComponentFuture<WasmComponentValueData> _writeViaStream(
    int handle,
    Object? streamValue,
    BigInt offset,
  ) {
    final result = WASIComponentFuture<WasmComponentValueData>(
      'filesystem-write-result-$handle',
    );
    final stream = _streamArgument(streamValue);
    if (stream == null) {
      result.writable.complete(
        _bindings.errorResult(WASIFilesystemError.invalid),
      );
      return result;
    }
    if (offset < BigInt.zero) {
      result.writable.complete(
        _bindings.errorResult(WASIFilesystemError.invalid),
      );
      return result;
    }
    final descriptor = _bindings.lookup(handle);
    final error = _bindings.writableDescriptorError(descriptor);
    if (error != null) {
      result.writable.complete(_bindings.errorResult(error));
      return result;
    }
    unawaited(
      table.borrowAsync<FilesystemDescriptor, void>(
        _bindings.descriptorType,
        handle,
        (descriptor) => _drainWriteStream(descriptor, stream, offset, result),
      ),
    );
    return result;
  }

  WASIComponentFuture<WasmComponentValueData> _appendViaStream(
    int handle,
    Object? streamValue,
  ) {
    final result = WASIComponentFuture<WasmComponentValueData>(
      'filesystem-append-result-$handle',
    );
    final stream = _streamArgument(streamValue);
    if (stream == null) {
      result.writable.complete(
        _bindings.errorResult(WASIFilesystemError.invalid),
      );
      return result;
    }
    final descriptor = _bindings.lookup(handle);
    final error = _bindings.writableDescriptorError(descriptor);
    if (error != null) {
      result.writable.complete(_bindings.errorResult(error));
      return result;
    }
    unawaited(
      table.borrowAsync<FilesystemDescriptor, void>(
        _bindings.descriptorType,
        handle,
        (descriptor) => _drainAppendStream(descriptor, stream, result),
      ),
    );
    return result;
  }

  Future<void> _drainAppendStream(
    FilesystemDescriptor descriptor,
    WASIComponentStream<int> stream,
    WASIComponentFuture<WasmComponentValueData> result,
  ) async {
    final key = descriptor.identity;
    final previous = _appendTails[key];
    final release = Completer<void>();
    final tail = release.future;
    _appendTails[key] = tail;
    try {
      if (previous != null) {
        await previous;
      }
      await _drainWriteStream(
        descriptor,
        stream,
        descriptor.currentSize,
        result,
      );
    } finally {
      release.complete();
      if (identical(_appendTails[key], tail)) {
        _appendTails.remove(key);
      }
    }
  }

  Future<void> _drainWriteStream(
    FilesystemDescriptor descriptor,
    WASIComponentStream<int> stream,
    BigInt initialOffset,
    WASIComponentFuture<WasmComponentValueData> result,
  ) async {
    var offset = initialOffset;
    try {
      while (true) {
        final chunk = await stream.readable.readWhenAvailable(8192);
        if (chunk.isEmpty) {
          break;
        }
        final mutation = descriptor.writeAt(offset, Uint8List.fromList(chunk));
        if (!mutation.isOk) {
          if (!stream.readable.isDropped && !stream.readable.isCancelled) {
            stream.readable.cancel();
          }
          _completeWriteResult(result, _bindings.mutationResult(mutation));
          return;
        }
        offset += BigInt.from(chunk.length);
      }
      _completeWriteResult(result, ok());
    } on WASIComponentAsyncEndpointStateError catch (error) {
      _completeWriteResult(
        result,
        error.failure == WASIComponentAsyncEndpointFailure.dropped
            ? ok()
            : _bindings.errorResult(WASIFilesystemError.io),
      );
    } catch (_) {
      _completeWriteResult(
        result,
        _bindings.errorResult(WASIFilesystemError.io),
      );
    }
  }

  void _completeWriteResult(
    WASIComponentFuture<WasmComponentValueData> result,
    WasmComponentValueData value,
  ) {
    if (result.writable.canComplete) {
      result.writable.complete(value);
    }
  }

  WASIComponentStream<int>? _streamArgument(Object? value) {
    if (value is WASIComponentStream<int>) {
      return value;
    }
    return null;
  }

  List<Object?> _readDirectory(int handle) {
    final stream = WASIComponentStream<WasmComponentValueData>(
      'filesystem-directory-$handle',
      maxBufferedElements: _directoryStreamBufferSize,
    );
    final result = WASIComponentFuture<WasmComponentValueData>(
      'filesystem-directory-result-$handle',
    );
    final descriptor = _bindings.lookup(handle);
    if (descriptor == null) {
      stream.writable.close();
      result.writable.complete(
        _bindings.errorResult(WASIFilesystemError.badDescriptor),
      );
      return <Object?>[stream, result];
    }
    if (descriptor.directory == null) {
      stream.writable.close();
      result.writable.complete(
        _bindings.errorResult(WASIFilesystemError.notDirectory),
      );
      return <Object?>[stream, result];
    }
    if (!descriptor.flags.contains('read')) {
      stream.writable.close();
      result.writable.complete(
        _bindings.errorResult(WASIFilesystemError.notPermitted),
      );
      return <Object?>[stream, result];
    }
    final entries = descriptor.entries.iterator;
    var exhausted = false;
    while (stream.writable.canWriteImmediately(1)) {
      if (!entries.moveNext()) {
        exhausted = true;
        break;
      }
      stream.writable.write(_bindings.directoryEntryData(entries.current));
    }
    if (exhausted) {
      stream.writable.close();
      result.writable.complete(ok());
    } else {
      unawaited(
        table.borrowAsync<FilesystemDescriptor, void>(
          _bindings.descriptorType,
          handle,
          (_) => _produceDirectoryRead(entries, stream, result),
        ),
      );
    }
    return <Object?>[stream, result];
  }

  Future<void> _produceDirectoryRead(
    Iterator<WASIFilesystemDirectoryEntry> entries,
    WASIComponentStream<WasmComponentValueData> stream,
    WASIComponentFuture<WasmComponentValueData> result,
  ) async {
    try {
      while (entries.moveNext()) {
        final count = await stream.writable.writeWhenAvailable(
          <WasmComponentValueData>[
            _bindings.directoryEntryData(entries.current),
          ],
        );
        if (count != 1) {
          throw StateError('filesystem directory stream made no progress');
        }
      }
      if (!stream.writable.isClosed) {
        stream.writable.close();
      }
      _completeWriteResult(result, ok());
    } catch (_) {
      if (!stream.writable.isClosed) {
        stream.writable.close();
      }
      _completeWriteResult(
        result,
        stream.readable.isDropped || stream.readable.isCancelled
            ? ok()
            : _bindings.errorResult(WASIFilesystemError.io),
      );
    }
  }
}

const int _fileStreamBufferSize = 65536;
const int _fileStreamChunkSize = 16384;
const int _directoryStreamBufferSize = 64;

/// Internal canonical ABI access to this host's resource identities.
extension WASIPreview3FilesystemResourceTypes on WASIPreview3FilesystemHost {
  /// Returns the actual nominal type owned by this host.
  WASIComponentResourceType<Object>? canonicalResourceType(
    String resourceName,
  ) => switch (resourceName) {
    'descriptor' => _bindings.descriptorType,
    _ => null,
  };
}
