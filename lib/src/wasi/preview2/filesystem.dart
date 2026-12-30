import 'dart:typed_data';

import '../../component/model.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/filesystem.dart';
import '../component/filesystem.dart';
import 'io.dart';

/// WASI 0.2 `wasi:filesystem` host imports.
base class WASIPreview2FilesystemHost {
  /// Creates a filesystem host with preopened guest directories.
  WASIPreview2FilesystemHost({
    Map<String, WASIFilesystemDirectory> preopens =
        const <String, WASIFilesystemDirectory>{},
    ComponentResourceTable? table,
    WASIPreview2StreamsHost? streamsHost,
  }) : this._(
         preopens: preopens,
         streamsHost: _resolveStreamsHost(table, streamsHost),
       );

  WASIPreview2FilesystemHost._({
    required Map<String, WASIFilesystemDirectory> preopens,
    required this.streamsHost,
  }) : _bindings = FilesystemBindings.preview2(streamsHost.table, preopens);
  final FilesystemBindings _bindings;

  static WASIPreview2StreamsHost _resolveStreamsHost(
    ComponentResourceTable? table,
    WASIPreview2StreamsHost? streamsHost,
  ) {
    if (streamsHost == null) return WASIPreview2StreamsHost(table: table);
    if (table != null && !identical(table, streamsHost.table)) {
      throw ArgumentError.value(
        streamsHost,
        'streamsHost',
        'must use the same component resource table as filesystem',
      );
    }
    return streamsHost;
  }

  /// Resource table used by both filesystem descriptors and streams.
  ComponentResourceTable get table => streamsHost.table;

  /// Streams host used by file read/write stream operations.
  final WASIPreview2StreamsHost streamsHost;
  late final ComponentResourceType<_WASIPreview2DirectoryEntryStream>
  _directoryEntryStreamType = table
      .defineType<_WASIPreview2DirectoryEntryStream>(
        'wasi:filesystem/types@0.2.0.directory-entry-stream',
      );

  /// Import callbacks keyed by canonical WIT adapter names.
  late final Map<String, WitAdapterCallback>
  imports = Map<String, WitAdapterCallback>.unmodifiable({
    ..._bindings.imports,
    'wasi:filesystem/types@0.2.0.descriptor.read-via-stream': (args) =>
        _readViaStream(handle(args[0]), u64(args[1])),
    'wasi:filesystem/types@0.2.0.descriptor.write-via-stream': (args) =>
        _writeViaStream(handle(args[0]), u64(args[1]), append: false),
    'wasi:filesystem/types@0.2.0.descriptor.append-via-stream': (args) =>
        _writeViaStream(handle(args[0]), BigInt.zero, append: true),
    'wasi:filesystem/types@0.2.0.descriptor.read': (args) =>
        _read(handle(args[0]), u64(args[1]), u64(args[2])),
    'wasi:filesystem/types@0.2.0.descriptor.write': (args) =>
        _write(handle(args[0]), _u8List(args[1]), u64(args[2])),
    'wasi:filesystem/types@0.2.0.descriptor.read-directory': (args) =>
        _readDirectory(handle(args[0])),
    'wasi:filesystem/types@0.2.0.directory-entry-stream.read-directory-entry':
        (args) => _readDirectoryEntry(handle(args[0])),
    'wasi:filesystem/types@0.2.0.filesystem-error-code': (args) =>
        _filesystemErrorCode(handle(args[0])),
  });

  ComponentValueData _readViaStream(int handle, BigInt offset) {
    final descriptor = _bindings.lookup(handle);
    final error = _bindings.readableDescriptorError(descriptor);
    if (error != null) {
      return _bindings.errorResult(error);
    }

    final file = descriptor!;
    final input = streamsHost.insertInputStream(
      fileInputStream((length) {
        final bytes = _readChunk(file, offset, length);
        if (bytes != null) offset += BigInt.from(bytes.length);
        return bytes;
      }, file.close),
    );
    file.retain();
    return ok(integerData(input));
  }

  Uint8List? _readChunk(FilesystemDescriptor file, BigInt offset, int length) {
    try {
      return file.read(offset, length);
    } on Exception {
      return null;
    } on StateError {
      return null;
    }
  }

  ComponentValueData _writeViaStream(
    int handle,
    BigInt offset, {
    required bool append,
  }) {
    final descriptor = _bindings.lookup(handle);
    final error = _bindings.writableDescriptorError(descriptor);
    if (error != null) {
      return _bindings.errorResult(error);
    }

    final file = descriptor!;
    String? write(Uint8List bytes) {
      final mutation = file.writeAt(append ? file.currentSize : offset, bytes);
      if (mutation.error case final error?) return preview2Error(error).label;
      if (!append) offset += BigInt.from(bytes.length);
      return null;
    }

    final output = streamsHost.insertOutputStream(
      fileOutputStream(write, file.close),
    );
    file.retain();
    return ok(integerData(output));
  }

  ComponentValueData _read(int handle, BigInt length, BigInt offset) {
    final descriptor = _bindings.lookup(handle);
    final error = _bindings.readableDescriptorError(descriptor);
    if (error != null) {
      return _bindings.errorResult(error);
    }

    final chunk = _readChunk(
      descriptor!,
      offset,
      _boundedLength(length, 65536),
    );
    if (chunk == null) return _bindings.errorResult(WASIFilesystemError.io);
    final eof = offset + BigInt.from(chunk.length) >= descriptor.currentSize;
    return ok(tuple([_u8ListData(chunk), _bool(eof)]));
  }

  ComponentValueData _write(int handle, List<int> bytes, BigInt offset) {
    final descriptor = _bindings.lookup(handle);
    final error = _bindings.writableDescriptorError(descriptor);
    if (error != null) {
      return _bindings.errorResult(error);
    }
    final mutation = descriptor!.writeAt(offset, Uint8List.fromList(bytes));
    if (!mutation.isOk) {
      return _bindings.mutationResult(mutation);
    }
    return ok(integerData(BigInt.from(bytes.length)));
  }

  ComponentValueData _readDirectory(int handle) {
    final descriptor = _bindings.lookup(handle);
    if (descriptor == null) {
      return _bindings.errorResult(WASIFilesystemError.badDescriptor);
    }
    final directory = descriptor.directory;
    if (directory == null) {
      return _bindings.errorResult(WASIFilesystemError.notDirectory);
    }
    if (!descriptor.flags.contains('read')) {
      return _bindings.errorResult(WASIFilesystemError.notPermitted);
    }
    final stream = table.insert<_WASIPreview2DirectoryEntryStream>(
      _directoryEntryStreamType,
      _WASIPreview2DirectoryEntryStream(descriptor.entries),
    );
    return ok(integerData(stream));
  }

  ComponentValueData _readDirectoryEntry(int handle) {
    final stream = _directoryEntryStream(handle);
    if (stream == null) {
      return _bindings.errorResult(WASIFilesystemError.badDescriptor);
    }
    final entry = stream.read();
    return ok(
      entry == null ? none() : some(_bindings.directoryEntryData(entry)),
    );
  }

  _WASIPreview2DirectoryEntryStream? _directoryEntryStream(int handle) {
    try {
      return table.get<_WASIPreview2DirectoryEntryStream>(
        _directoryEntryStreamType,
        handle,
      );
    } on StateError {
      return null;
    }
  }

  ComponentValueData _filesystemErrorCode(int errorHandle) {
    final code = streamsHost.errorHost.debugString(errorHandle);
    for (final error in WASIFilesystemError.values) {
      if (error.errorCode == code) return some(preview2Error(error));
    }
    return none();
  }
}

final class _WASIPreview2DirectoryEntryStream {
  _WASIPreview2DirectoryEntryStream(
    Iterable<WASIFilesystemDirectoryEntry> entries,
  ) : _entries = List<WASIFilesystemDirectoryEntry>.of(entries);

  final List<WASIFilesystemDirectoryEntry> _entries;
  int _offset = 0;

  WASIFilesystemDirectoryEntry? read() {
    if (_offset >= _entries.length) {
      return null;
    }
    return _entries[_offset++];
  }
}

ComponentValueData _bool(bool value) {
  return ComponentValueData(
    kind: ComponentValueDataKind.boolean,
    rawBytes: Uint8List(0),
    boolean: value,
  );
}

ComponentValueData _u8ListData(List<int> bytes) {
  return list([for (final byte in bytes) integerData(byte)]);
}

List<int> _u8List(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.list) {
    throw StateError('Expected list<u8>.');
  }
  return [
    for (final item in value.items)
      if (item.kind == ComponentValueDataKind.integer)
        _u8(item.integer)
      else
        throw StateError('Expected u8 list item.'),
  ];
}

int _u8(Object? value) {
  return switch (value) {
    int() when value >= 0 && value <= 0xff => value,
    BigInt() when value >= BigInt.zero && value <= BigInt.from(0xff) =>
      value.toInt(),
    _ => throw StateError('Expected u8 value, got $value.'),
  };
}

int _boundedLength(BigInt value, int available) {
  if (value <= BigInt.zero || available <= 0) {
    return 0;
  }
  final max = BigInt.from(available);
  return (value < max ? value : max).toInt();
}

/// Internal canonical ABI access to this host's resource identities.
extension WASIPreview2FilesystemResourceTypes on WASIPreview2FilesystemHost {
  /// Returns the actual nominal type owned by this host.
  ComponentResourceType<Object>? canonicalResourceType(String resourceName) =>
      switch (resourceName) {
        'descriptor' => _bindings.descriptorType,
        'directory-entry-stream' => _directoryEntryStreamType,
        _ => null,
      };
}
