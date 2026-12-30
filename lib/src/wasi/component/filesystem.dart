import 'dart:typed_data';

import '../../component/model.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/filesystem.dart';

/// Shared filesystem operations. Each adapter supplies its own stream ABI.
final class FilesystemBindings {
  /// Binds the enum-based filesystem interface to its resource table.
  FilesystemBindings.preview2(
    this.table,
    Map<String, WASIFilesystemDirectory> preopens,
  ) : _version = '0.2.0',
      _preopens = Map.unmodifiable(preopens);

  /// Binds the variant-based filesystem interface to its resource table.
  FilesystemBindings.preview3(
    this.table,
    Map<String, WASIFilesystemDirectory> preopens,
  ) : _version = '0.3.0',
      _preopens = Map.unmodifiable(preopens);

  /// Resource table shared by this host and its streams.
  final WASIComponentResourceTable table;
  final String _version;
  final Map<String, WASIFilesystemDirectory> _preopens;
  bool get _usesVariants => _version == '0.3.0';

  /// Nominal descriptor identity for this interface and table.
  late final WASIComponentResourceType<FilesystemDescriptor> descriptorType =
      table.defineType<FilesystemDescriptor>(
        'wasi:filesystem/types@$_version.descriptor',
        onDrop: (descriptor) => descriptor.close(),
      );

  /// Import callbacks keyed by canonical WIT adapter names.
  late final Map<String, WASIComponentWitAdapterCallback>
  imports = Map<String, WASIComponentWitAdapterCallback>.unmodifiable({
    'wasi:filesystem/preopens@$_version.get-directories': (_) =>
        _getDirectories(),
    'wasi:filesystem/types@$_version.descriptor.advise': (args) => _advise(
      handle(args[0]),
      u64(args[1]),
      u64(args[2]),
      args[3] as WasmComponentValueData,
    ),
    'wasi:filesystem/types@$_version.descriptor.sync-data': (args) =>
        _sync(handle(args[0]), dataOnly: true),
    'wasi:filesystem/types@$_version.descriptor.get-flags': (args) =>
        _getFlags(handle(args[0])),
    'wasi:filesystem/types@$_version.descriptor.get-type': (args) =>
        _getType(handle(args[0])),
    'wasi:filesystem/types@$_version.descriptor.set-size': (args) =>
        _setSize(handle(args[0]), u64(args[1])),
    'wasi:filesystem/types@$_version.descriptor.set-times': (args) =>
        _setTimes(handle(args[0]), args[1], args[2]),
    'wasi:filesystem/types@$_version.descriptor.sync': (args) =>
        _sync(handle(args[0])),
    'wasi:filesystem/types@$_version.descriptor.create-directory-at': (args) =>
        _createDirectoryAt(handle(args[0]), args[1] as String),
    'wasi:filesystem/types@$_version.descriptor.stat': (args) =>
        _stat(handle(args[0])),
    'wasi:filesystem/types@$_version.descriptor.stat-at': (args) => _statAt(
      handle(args[0]),
      args[1] as WasmComponentValueData,
      args[2] as String,
    ),
    'wasi:filesystem/types@$_version.descriptor.set-times-at': (args) =>
        _setTimesAt(
          handle(args[0]),
          args[1] as WasmComponentValueData,
          args[2] as String,
          args[3],
          args[4],
        ),
    'wasi:filesystem/types@$_version.descriptor.link-at': (args) => _linkAt(
      handle(args[0]),
      args[1] as WasmComponentValueData,
      args[2] as String,
      handle(args[3]),
      args[4] as String,
    ),
    'wasi:filesystem/types@$_version.descriptor.open-at': (args) => _openAt(
      handle(args[0]),
      args[1] as WasmComponentValueData,
      args[2] as String,
      args[3] as WasmComponentValueData,
      args[4] as WasmComponentValueData,
    ),
    'wasi:filesystem/types@$_version.descriptor.readlink-at': (args) =>
        _readLinkAt(handle(args[0]), args[1] as String),
    'wasi:filesystem/types@$_version.descriptor.remove-directory-at': (args) =>
        _removeDirectoryAt(handle(args[0]), args[1] as String),
    'wasi:filesystem/types@$_version.descriptor.rename-at': (args) => _renameAt(
      handle(args[0]),
      args[1] as String,
      handle(args[2]),
      args[3] as String,
    ),
    'wasi:filesystem/types@$_version.descriptor.symlink-at': (args) =>
        _symlinkAt(handle(args[0]), args[1] as String, args[2] as String),
    'wasi:filesystem/types@$_version.descriptor.unlink-file-at': (args) =>
        _unlinkFileAt(handle(args[0]), args[1] as String),
    'wasi:filesystem/types@$_version.descriptor.is-same-object': (args) =>
        _isSameObject(handle(args[0]), handle(args[1])),
    'wasi:filesystem/types@$_version.descriptor.metadata-hash': (args) =>
        _metadataHash(handle(args[0])),
    'wasi:filesystem/types@$_version.descriptor.metadata-hash-at': (args) =>
        _metadataHashAt(
          handle(args[0]),
          args[1] as WasmComponentValueData,
          args[2] as String,
        ),
  });

  int _insertDescriptor(FilesystemDescriptor descriptor) {
    return table.insert<FilesystemDescriptor>(descriptorType, descriptor);
  }

  WasmComponentValueData _openDescriptor(
    FilesystemDescriptor descriptor, {
    bool truncate = false,
  }) {
    final opened = descriptor.open();
    if (!opened.isOk) return mutationResult(opened);
    var installed = false;
    try {
      if (truncate) {
        final resized = descriptor.setSize(BigInt.zero);
        if (!resized.isOk) return mutationResult(resized);
      }
      final handle = _insertDescriptor(descriptor);
      installed = true;
      return ok(integerData(handle));
    } finally {
      if (!installed) descriptor.close();
    }
  }

  /// Returns a live descriptor, rejecting missing handles and replaced grants.
  FilesystemDescriptor? lookup(int handle) {
    try {
      final descriptor = table.get<FilesystemDescriptor>(
        descriptorType,
        handle,
      );
      return descriptor.isCurrent ? descriptor : null;
    } on StateError {
      return null;
    }
  }

  WasmComponentValueData _getDirectories() => list([
    for (final item in _preopens.entries)
      _preopen(FilesystemDescriptor.preopen(item.key, item.value)),
  ]);
  WasmComponentValueData _preopen(FilesystemDescriptor descriptor) => tuple([
    integerData(_insertDescriptor(descriptor)),
    _stringData(descriptor.guestPath),
  ]);

  WASIFilesystemError? _fileError(FilesystemDescriptor? descriptor) =>
      switch (descriptor?.kind) {
        null => WASIFilesystemError.badDescriptor,
        WASIFilesystemDescriptorKind.directory =>
          WASIFilesystemError.isDirectory,
        WASIFilesystemDescriptorKind.regularFile => null,
        _ => WASIFilesystemError.invalid,
      };

  /// Checks file type and read permissions for a file operation.
  WASIFilesystemError? readableDescriptorError(
    FilesystemDescriptor? descriptor,
  ) =>
      _fileError(descriptor) ??
      (descriptor!.flags.contains('read')
          ? null
          : WASIFilesystemError.notPermitted);

  /// Checks file type and write permissions for a file operation.
  WASIFilesystemError? writableDescriptorError(
    FilesystemDescriptor? descriptor,
  ) => _fileError(descriptor) ?? _writeAccessError(descriptor!);

  WASIFilesystemError? _writeAccessError(FilesystemDescriptor descriptor) {
    if (!descriptor.canMutate) return WASIFilesystemError.readOnly;
    final permission = descriptor.directory == null
        ? 'write'
        : 'mutate-directory';
    if (descriptor.flags.contains(permission)) return null;
    return _usesVariants
        ? WASIFilesystemError.access
        : WASIFilesystemError.readOnly;
  }

  WASIFilesystemError? _mutableDirectoryDescriptorError(
    FilesystemDescriptor? descriptor,
  ) {
    if (descriptor == null) {
      return WASIFilesystemError.badDescriptor;
    }
    if (descriptor.directory == null) {
      return WASIFilesystemError.notDirectory;
    }
    if (!descriptor.canMutate ||
        !descriptor.flags.contains('mutate-directory')) {
      return WASIFilesystemError.readOnly;
    }
    return null;
  }

  WasmComponentValueData _advise(
    int handle,
    BigInt offset,
    BigInt length,
    WasmComponentValueData advice,
  ) {
    final descriptor = lookup(handle);
    if (descriptor == null ||
        descriptor.kind != WASIFilesystemDescriptorKind.regularFile) {
      return errorResult(WASIFilesystemError.badDescriptor);
    }
    final label = advice.label;
    if (label == null || !_adviceLabels.contains(label)) {
      return errorResult(WASIFilesystemError.invalid);
    }
    return mutationResult(descriptor.advise(offset, length, label));
  }

  WasmComponentValueData _sync(int handle, {bool dataOnly = false}) {
    final descriptor = lookup(handle);
    if (descriptor == null) {
      return errorResult(WASIFilesystemError.badDescriptor);
    }
    if (descriptor.kind != WASIFilesystemDescriptorKind.regularFile) {
      return errorResult(WASIFilesystemError.unsupported);
    }
    if (!descriptor.flags.contains('write')) {
      return ok();
    }
    return mutationResult(dataOnly ? descriptor.syncData() : descriptor.sync());
  }

  WasmComponentValueData _getFlags(int handle) {
    final descriptor = lookup(handle);
    if (descriptor == null) {
      return errorResult(WASIFilesystemError.badDescriptor);
    }
    return ok(
      _flagsData(<String>[
        for (final flag in _descriptorFlagOrder)
          if (descriptor.flags.contains(flag)) flag,
      ]),
    );
  }

  WasmComponentValueData _setSize(int handle, BigInt size) {
    final descriptor = lookup(handle);
    final error = writableDescriptorError(descriptor);
    if (error != null) {
      return errorResult(error);
    }
    return mutationResult(descriptor!.setSize(size));
  }

  WasmComponentValueData _setTimes(
    int handle,
    Object? accessTimestamp,
    Object? modificationTimestamp,
  ) {
    final descriptor = lookup(handle);
    if (descriptor == null) {
      return errorResult(WASIFilesystemError.badDescriptor);
    }
    final update = _timestampUpdate(accessTimestamp, modificationTimestamp);
    final error = update.error;
    if (error != null) {
      return errorResult(error);
    }

    final access = _writeAccessError(descriptor);
    return access == null
        ? mutationResult(descriptor.setTimes(update.update!))
        : errorResult(access);
  }

  WasmComponentValueData _getType(int handle) {
    final descriptor = lookup(handle);
    if (descriptor == null) {
      return errorResult(WASIFilesystemError.badDescriptor);
    }
    return ok(
      _descriptorTypeData(
        descriptor.kind,
        otherTypeName: descriptor.otherTypeName,
      ),
    );
  }

  WasmComponentValueData _stat(int handle) {
    final descriptor = lookup(handle);
    if (descriptor == null) {
      return errorResult(WASIFilesystemError.badDescriptor);
    }
    return ok(_descriptorStatData(descriptor));
  }

  WasmComponentValueData _statAt(
    int handle,
    WasmComponentValueData flags,
    String path,
  ) {
    final base = lookup(handle);
    if (base == null) return errorResult(WASIFilesystemError.badDescriptor);
    final resolved = base.resolve(
      path,
      followFinalSymlink: flags.labels.contains('symlink-follow'),
    );
    final error = resolved.error;
    return error == null
        ? ok(_descriptorStatData(resolved.descriptor!))
        : errorResult(error);
  }

  WasmComponentValueData _createDirectoryAt(int handle, String path) {
    final base = lookup(handle);
    final descriptorError = _mutableDirectoryDescriptorError(base);
    if (descriptorError != null) {
      return errorResult(descriptorError);
    }
    if (path == '.') {
      return errorResult(WASIFilesystemError.exist);
    }
    final target = base!.resolveParent(path);
    final error = target.error;
    if (error != null) {
      return errorResult(error);
    }
    final parent = target.parent!;
    if (!parent.canMutate) {
      return errorResult(WASIFilesystemError.readOnly);
    }
    return mutationResult(parent.createDirectory(target.name));
  }

  WasmComponentValueData _setTimesAt(
    int handle,
    WasmComponentValueData flags,
    String path,
    Object? accessTimestamp,
    Object? modificationTimestamp,
  ) {
    final base = lookup(handle);
    final descriptorError = _mutableDirectoryDescriptorError(base);
    if (descriptorError != null) {
      return errorResult(descriptorError);
    }
    final update = _timestampUpdate(accessTimestamp, modificationTimestamp);
    final updateError = update.error;
    if (updateError != null) {
      return errorResult(updateError);
    }
    final resolved = base!.resolve(
      path,
      followFinalSymlink: flags.labels.contains('symlink-follow'),
    );
    final resolvedError = resolved.error;
    if (resolvedError != null) {
      return errorResult(resolvedError);
    }
    return mutationResult(resolved.descriptor!.setTimes(update.update!));
  }

  WasmComponentValueData _removeDirectoryAt(int handle, String path) {
    final base = lookup(handle);
    final descriptorError = _mutableDirectoryDescriptorError(base);
    if (descriptorError != null) {
      return errorResult(descriptorError);
    }
    if (path.endsWith('/')) {
      final resolved = base!.resolve(path, followFinalSymlink: true);
      final error = resolved.error;
      if (error != null) {
        return errorResult(error);
      }
    }
    final target = base!.resolveParent(path);
    final error = target.error;
    if (error != null) {
      return errorResult(error);
    }
    final parent = target.parent!;
    if (!parent.canMutate) {
      return errorResult(WASIFilesystemError.readOnly);
    }
    return mutationResult(parent.removeDirectory(target.name));
  }

  WasmComponentValueData _unlinkFileAt(int handle, String path) {
    final base = lookup(handle);
    final descriptorError = _mutableDirectoryDescriptorError(base);
    if (descriptorError != null) {
      return errorResult(descriptorError);
    }
    if (path == '.' || path == '..') {
      return errorResult(WASIFilesystemError.isDirectory);
    }
    final target = base!.resolveParent(path);
    final error = target.error;
    if (error != null) {
      return errorResult(error);
    }
    final parent = target.parent!;
    if (!parent.canMutate) {
      return errorResult(WASIFilesystemError.readOnly);
    }
    return mutationResult(parent.unlinkFile(target.name));
  }

  WasmComponentValueData _linkAt(
    int oldHandle,
    WasmComponentValueData oldPathFlags,
    String oldPath,
    int newHandle,
    String newPath,
  ) {
    final newBase = lookup(newHandle);
    final targetDescriptorError = _mutableDirectoryDescriptorError(newBase);
    if (targetDescriptorError != null) {
      return errorResult(targetDescriptorError);
    }
    final oldBase = lookup(oldHandle);
    if (oldBase == null) return errorResult(WASIFilesystemError.badDescriptor);
    final source = oldBase.resolveExistingTarget(
      oldPath,
      followFinalSymlink: oldPathFlags.labels.contains('symlink-follow'),
    );
    final sourceError = source.error;
    if (sourceError != null) {
      return errorResult(sourceError);
    }
    final target = newBase!.resolveParent(newPath);
    final targetError = target.error;
    if (targetError != null) {
      return errorResult(targetError);
    }
    final targetParent = target.parent!;
    if (!targetParent.canMutate) {
      return errorResult(WASIFilesystemError.readOnly);
    }
    return mutationResult(
      source.parent!.link(source.name, targetParent, target.name),
    );
  }

  WasmComponentValueData _renameAt(
    int oldHandle,
    String oldPath,
    int newHandle,
    String newPath,
  ) {
    final oldBase = lookup(oldHandle);
    final sourceDescriptorError = _mutableDirectoryDescriptorError(oldBase);
    if (sourceDescriptorError != null) {
      return errorResult(sourceDescriptorError);
    }
    final newBase = lookup(newHandle);
    final targetDescriptorError = _mutableDirectoryDescriptorError(newBase);
    if (targetDescriptorError != null) {
      return errorResult(targetDescriptorError);
    }
    final source = oldBase!.resolveParent(oldPath);
    final sourceError = source.error;
    if (sourceError != null) {
      return errorResult(sourceError);
    }
    final target = newBase!.resolveParent(newPath);
    final targetError = target.error;
    if (targetError != null) {
      return errorResult(targetError);
    }
    return mutationResult(
      source.parent!.rename(source.name, target.parent!, target.name),
    );
  }

  WasmComponentValueData _symlinkAt(
    int handle,
    String targetPath,
    String linkPath,
  ) {
    final base = lookup(handle);
    final descriptorError = _mutableDirectoryDescriptorError(base);
    if (descriptorError != null) {
      return errorResult(descriptorError);
    }
    if (!isRelativeWasiPath(targetPath)) {
      return errorResult(WASIFilesystemError.notPermitted);
    }
    final target = base!.resolveParent(linkPath);
    final error = target.error;
    if (error != null) {
      return errorResult(error);
    }
    final parent = target.parent!;
    if (!parent.canMutate) {
      return errorResult(WASIFilesystemError.readOnly);
    }
    return mutationResult(parent.symlink(targetPath, target.name));
  }

  WasmComponentValueData _readLinkAt(int handle, String path) {
    final base = lookup(handle);
    if (base == null) return errorResult(WASIFilesystemError.badDescriptor);
    final target = base.resolveParent(path);
    final error = target.error;
    if (error != null) {
      return errorResult(error);
    }
    final result = target.parent!.readLink(target.name);
    final readError = result.error;
    if (readError != null) {
      return errorResult(readError);
    }
    final linkTarget = result.target ?? '';
    return linkTarget.startsWith('/')
        ? errorResult(WASIFilesystemError.notPermitted)
        : ok(_stringData(linkTarget));
  }

  WasmComponentValueData _openAt(
    int handle,
    WasmComponentValueData pathFlags,
    String path,
    WasmComponentValueData openFlags,
    WasmComponentValueData flags,
  ) {
    final base = lookup(handle);
    if (base == null) {
      return errorResult(WASIFilesystemError.badDescriptor);
    }
    if (base.directory == null) {
      return errorResult(WASIFilesystemError.notDirectory);
    }
    final effectiveFlags = _effectiveDescriptorFlags(
      openFlags.labels,
      flags.labels,
    );
    if (openFlags.labels.contains('truncate') &&
        !effectiveFlags.contains('write')) {
      return errorResult(WASIFilesystemError.invalid);
    }
    if ((_flagsContainMutation(effectiveFlags) ||
            _openFlagsContainMutation(openFlags)) &&
        (!base.canMutate || !base.flags.contains('mutate-directory'))) {
      return errorResult(WASIFilesystemError.readOnly);
    }
    final resolved = base.resolve(
      path,
      followFinalSymlink: pathFlags.labels.contains('symlink-follow'),
    );
    final descriptor = resolved.descriptor;
    if (descriptor == null) {
      if (openFlags.labels.contains('create') &&
          !openFlags.labels.contains('directory') &&
          resolved.error == WASIFilesystemError.noEntry) {
        return _createFileAt(base, path, effectiveFlags);
      }
      return errorResult(resolved.error ?? WASIFilesystemError.noEntry);
    }
    if (openFlags.labels.contains('create') &&
        openFlags.labels.contains('exclusive')) {
      return errorResult(WASIFilesystemError.exist);
    }
    if (openFlags.labels.contains('directory') &&
        descriptor.kind != WASIFilesystemDescriptorKind.directory) {
      return errorResult(WASIFilesystemError.notDirectory);
    }
    if (_flagsContainMutation(effectiveFlags) && !descriptor.canMutate) {
      return errorResult(WASIFilesystemError.readOnly);
    }
    if (effectiveFlags.contains('mutate-directory') &&
        descriptor.kind != WASIFilesystemDescriptorKind.directory) {
      return errorResult(WASIFilesystemError.invalid);
    }
    if (effectiveFlags.contains('write') &&
        effectiveFlags.contains('file-integrity-sync') &&
        !descriptor.supportsSync) {
      return errorResult(WASIFilesystemError.unsupported);
    }
    if (effectiveFlags.contains('write') &&
        effectiveFlags.contains('data-integrity-sync') &&
        !descriptor.supportsSyncData) {
      return errorResult(WASIFilesystemError.unsupported);
    }
    return _openDescriptor(
      descriptor.withFlags(effectiveFlags),
      truncate: openFlags.labels.contains('truncate'),
    );
  }

  WasmComponentValueData _createFileAt(
    FilesystemDescriptor base,
    String path,
    Set<String> flags,
  ) {
    final target = base.resolveParent(path);
    final error = target.error;
    if (error != null) {
      return errorResult(error);
    }
    final parent = target.parent!;
    if (!parent.canMutate) {
      return errorResult(WASIFilesystemError.readOnly);
    }
    final directory = parent.directory!;
    if (flags.contains('mutate-directory')) {
      return errorResult(WASIFilesystemError.invalid);
    }
    if (_flagsContainMutation(flags) && !directory.createdFileCanMutate) {
      return errorResult(WASIFilesystemError.readOnly);
    }
    if (flags.contains('write') &&
        flags.contains('file-integrity-sync') &&
        !directory.createdFileSupportsSync) {
      return errorResult(WASIFilesystemError.unsupported);
    }
    if (flags.contains('write') &&
        flags.contains('data-integrity-sync') &&
        !directory.createdFileSupportsSyncData) {
      return errorResult(WASIFilesystemError.unsupported);
    }

    final created = parent.createFile(target.name);
    if (!created.result.isOk) return mutationResult(created.result);
    return _openDescriptor(created.descriptor!.withFlags(flags));
  }

  bool _isSameObject(int left, int right) {
    final leftDescriptor = lookup(left);
    final rightDescriptor = lookup(right);
    if (leftDescriptor == null || rightDescriptor == null) {
      return false;
    }

    return leftDescriptor.identity == rightDescriptor.identity;
  }

  WasmComponentValueData _metadataHash(int handle) {
    final descriptor = lookup(handle);
    if (descriptor == null) {
      return errorResult(WASIFilesystemError.badDescriptor);
    }
    return ok(_metadataHashData(descriptor));
  }

  WasmComponentValueData _metadataHashAt(
    int handle,
    WasmComponentValueData flags,
    String path,
  ) {
    final base = lookup(handle);
    if (base == null) return errorResult(WASIFilesystemError.badDescriptor);
    final resolved = base.resolve(
      path,
      followFinalSymlink: flags.labels.contains('symlink-follow'),
    );
    final error = resolved.error;
    return error == null
        ? ok(_metadataHashData(resolved.descriptor!))
        : errorResult(error);
  }

  WasmComponentValueData _metadataHashData(FilesystemDescriptor descriptor) {
    final hash = descriptor.metadataHash;
    return _record([integerData(hash.lower), integerData(hash.upper)]);
  }

  /// Encodes a host mutation as a WIT result.
  WasmComponentValueData mutationResult(WASIFilesystemResult result) =>
      result.error == null
      ? ok()
      : errorResult(result.error!, result.otherMessage);

  WasmComponentValueData _descriptorTypeData(
    WASIFilesystemDescriptorKind kind, {
    String? otherTypeName,
  }) {
    if (!_usesVariants) {
      return kind == WASIFilesystemDescriptorKind.other
          ? _enumData('unknown', 0)
          : _enumData(kind.label, kind.index + 1);
    }
    return _variant(
      kind.label,
      kind.index,
      kind == WASIFilesystemDescriptorKind.other
          ? _optionalString(otherTypeName)
          : null,
    );
  }

  WasmComponentValueData _optionalString(String? value) =>
      value == null ? none() : some(_stringData(value));

  WasmComponentValueData _errorData(
    WASIFilesystemError error,
    String? message,
  ) {
    if (!_usesVariants) return preview2Error(error);
    if (error == WASIFilesystemError.wouldBlock) {
      return _variant(
        'other',
        WASIFilesystemError.other.index,
        _optionalString(error.errorCode),
      );
    }
    return _variant(
      error.errorCode,
      error.index,
      error == WASIFilesystemError.other ? _optionalString(message) : null,
    );
  }

  /// Encodes a failure in the bound version's error type.
  WasmComponentValueData errorResult(
    WASIFilesystemError error, [
    String? message,
  ]) {
    return WasmComponentValueData(
      kind: WasmComponentValueDataKind.result,
      rawBytes: Uint8List(0),
      index: 1,
      label: 'error',
      isOk: false,
      associatedValue: _errorData(error, message),
    );
  }

  WasmComponentValueData _descriptorStatData(FilesystemDescriptor descriptor) {
    final metadata = descriptor.metadata;
    return _record(<WasmComponentValueData>[
      _descriptorTypeData(
        descriptor.kind,
        otherTypeName: descriptor.otherTypeName,
      ),
      integerData(metadata.linkCount ?? BigInt.one),
      integerData(metadata.size ?? descriptor.currentSize),
      _optionalInstantData(metadata.accessTimeNanos),
      _optionalInstantData(metadata.modificationTimeNanos),
      _optionalInstantData(metadata.statusChangeTimeNanos),
    ]);
  }

  /// Lowers a directory entry using this version's descriptor type.
  WasmComponentValueData directoryEntryData(
    WASIFilesystemDirectoryEntry entry,
  ) {
    return _record(<WasmComponentValueData>[
      _descriptorTypeData(entry.kind, otherTypeName: entry.otherTypeName),
      _stringData(entry.name),
    ]);
  }

  ({WASIFilesystemTimestampUpdate? update, WASIFilesystemError? error})
  _timestampUpdate(Object? accessTimestamp, Object? modificationTimestamp) {
    final now =
        BigInt.from(DateTime.now().toUtc().microsecondsSinceEpoch) *
        BigInt.from(1000);
    final access = _timestampNanosFromUpdate(accessTimestamp, now);
    final accessError = access.error;
    if (accessError != null) {
      return (update: null, error: accessError);
    }
    final modification = _timestampNanosFromUpdate(modificationTimestamp, now);
    final modificationError = modification.error;
    if (modificationError != null) {
      return (update: null, error: modificationError);
    }
    return (
      update: WASIFilesystemTimestampUpdate(
        accessTimeNanos: access.nanos,
        modificationTimeNanos: modification.nanos,
      ),
      error: null,
    );
  }

  ({BigInt? nanos, WASIFilesystemError? error}) _timestampNanosFromUpdate(
    Object? value,
    BigInt now,
  ) {
    if (value is! WasmComponentValueData ||
        value.kind != WasmComponentValueDataKind.variant) {
      return (nanos: null, error: WASIFilesystemError.invalid);
    }
    final label = value.label;
    final index = value.index;
    if (label == 'no-change' || (label == null && index == 0)) {
      return (nanos: null, error: null);
    }
    if (label == 'now' || (label == null && index == 1)) {
      return (nanos: now, error: null);
    }
    if (label == 'timestamp' || (label == null && index == 2)) {
      final instant = value.associatedValue;
      if (instant == null) {
        return (nanos: null, error: WASIFilesystemError.invalid);
      }
      return _instantNanos(instant);
    }
    return (nanos: null, error: WASIFilesystemError.invalid);
  }

  ({BigInt? nanos, WASIFilesystemError? error}) _instantNanos(
    WasmComponentValueData instant,
  ) {
    if (instant.kind != WasmComponentValueDataKind.record ||
        instant.items.length != 2) {
      return (nanos: null, error: WASIFilesystemError.invalid);
    }
    final seconds = _integerBigInt(instant.items[0].integer);
    final nanoseconds = _integerBigInt(instant.items[1].integer);
    if (seconds == null ||
        (!_usesVariants && seconds.isNegative) ||
        nanoseconds == null ||
        nanoseconds < BigInt.zero ||
        nanoseconds >= BigInt.from(1000000000)) {
      return (nanos: null, error: WASIFilesystemError.invalid);
    }
    return (
      nanos: seconds * BigInt.from(1000000000) + nanoseconds,
      error: null,
    );
  }

  WasmComponentValueData _optionalInstantData(BigInt? nanos) {
    if (nanos == null || (!_usesVariants && nanos.isNegative)) {
      return none();
    }
    final second = BigInt.from(1000000000);
    final nanoseconds = (nanos % second).toInt();
    final seconds = (nanos - BigInt.from(nanoseconds)) ~/ second;
    return some(
      _record(<WasmComponentValueData>[
        integerData(seconds),
        integerData(nanoseconds),
      ]),
    );
  }

  Set<String> _effectiveDescriptorFlags(
    Iterable<String> openFlags,
    Iterable<String> requestedFlags,
  ) {
    final flags = <String>{...requestedFlags};
    if (!_usesVariants) return flags;
    if (flags.isEmpty) {
      flags.add('read');
    }
    if (openFlags.contains('create')) {
      flags.add('write');
    }
    return flags;
  }
}

/// Encodes a filesystem failure as a Preview2 enum.
WasmComponentValueData preview2Error(WASIFilesystemError error) {
  // Preview2 places would-block immediately after access and has no other.
  final code = error == WASIFilesystemError.other
      ? WASIFilesystemError.io
      : error;
  final index = switch (code) {
    WASIFilesystemError.access => 0,
    WASIFilesystemError.wouldBlock => 1,
    _ => code.index + 1,
  };
  return _enumData(code.errorCode, index);
}

/// Decodes the handle carried by a canonical resource argument.
int handle(Object? value) {
  return switch (value) {
    int() => value,
    BigInt() => value.toInt(),
    _ => -1,
  };
}

/// Reads a file offset or length without narrowing 64-bit values.
BigInt u64(Object? value) {
  return switch (value) {
    BigInt() => value,
    int() => BigInt.from(value),
    _ => BigInt.zero,
  };
}

BigInt? _integerBigInt(Object? integer) {
  return switch (integer) {
    BigInt() => integer,
    int() => BigInt.from(integer),
    _ => null,
  };
}

bool _flagsContainMutation(Set<String> flags) {
  return flags.contains('write') || flags.contains('mutate-directory');
}

const Set<String> _adviceLabels = <String>{
  'normal',
  'sequential',
  'random',
  'will-need',
  'dont-need',
  'no-reuse',
};

const List<String> _descriptorFlagOrder = <String>[
  'read',
  'write',
  'file-integrity-sync',
  'data-integrity-sync',
  'requested-write-sync',
  'mutate-directory',
];

bool _openFlagsContainMutation(WasmComponentValueData flags) {
  return flags.labels.contains('create') || flags.labels.contains('truncate');
}

/// Builds a successful WIT result.
WasmComponentValueData ok([WasmComponentValueData? associatedValue]) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.result,
    rawBytes: Uint8List(0),
    index: 0,
    label: 'ok',
    isOk: true,
    associatedValue: associatedValue,
  );
}

WasmComponentValueData _flagsData(List<String> labels) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.flags,
    rawBytes: Uint8List(0),
    labels: labels,
  );
}

/// Lowers a list of filesystem values.
WasmComponentValueData list(List<WasmComponentValueData> items) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.list,
    rawBytes: Uint8List(0),
    items: items,
  );
}

/// Lowers a positional filesystem result.
WasmComponentValueData tuple(List<WasmComponentValueData> items) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.tuple,
    rawBytes: Uint8List(0),
    items: items,
  );
}

WasmComponentValueData _record(List<WasmComponentValueData> items) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.record,
    rawBytes: Uint8List(0),
    items: items,
  );
}

WasmComponentValueData _variant(
  String label,
  int index, [
  WasmComponentValueData? associatedValue,
]) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.variant,
    rawBytes: Uint8List(0),
    index: index,
    label: label,
    associatedValue: associatedValue,
  );
}

WasmComponentValueData _enumData(String label, int index) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.enumeration,
    rawBytes: Uint8List(0),
    index: index,
    label: label,
  );
}

/// Wraps a present optional value.
WasmComponentValueData some(WasmComponentValueData value) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.option,
    rawBytes: Uint8List(0),
    index: 1,
    label: 'some',
    isSome: true,
    associatedValue: value,
  );
}

/// Encodes an absent optional value.
WasmComponentValueData none() {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.option,
    rawBytes: Uint8List(0),
    index: 0,
    label: 'none',
    isSome: false,
  );
}

WasmComponentValueData _stringData(String value) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.string,
    rawBytes: Uint8List(0),
    string: value,
  );
}

/// Lowers an integer field or resource index.
WasmComponentValueData integerData(Object value) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.integer,
    rawBytes: Uint8List(0),
    integer: value,
  );
}
