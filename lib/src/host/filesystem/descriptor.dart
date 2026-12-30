part of '../filesystem.dart';

/// The opened object, its granted flags, and the name used for path resolution.
/// Component resource tables own handles, while derived streams retain the
/// opened object until the last stream or descriptor is dropped.
final class FilesystemDescriptor {
  FilesystemDescriptor._(
    this.guestPath,
    this._node,
    this.flags,
    this._identity,
  );

  /// Grants a directory and its configured mutation rights at a guest path.
  factory FilesystemDescriptor.preopen(
    String path,
    WASIFilesystemDirectory directory,
  ) => FilesystemDescriptor._(
    _normalizePreopenPath(path),
    _Node(
      WASIFilesystemDescriptorKind.directory,
      directory: directory,
      canMutate: directory.canMutate,
    ),
    Set.unmodifiable({'read', if (directory.canMutate) 'mutate-directory'}),
    directory,
  );

  FilesystemDescriptor _child(WASIFilesystemDirectoryEntry entry) {
    final path = guestPath == '/'
        ? '/${entry.name}'
        : '$guestPath/${entry.name}';
    return FilesystemDescriptor._(
      path,
      entry._node,
      const {},
      directory!._entriesProvider == null
          ? entry.directory ?? entry._node
          : path,
    );
  }

  /// Absolute guest name used to resolve relative paths.
  final String guestPath;
  final _Node _node;
  final Object _identity;

  /// Access and durability flags granted to this descriptor.
  final Set<String> flags;
  int _owners = 1;

  /// Whether the backing directory still matches its initial grant.
  bool get isCurrent => isCurrentDirectory(directory?.mutationContext);

  /// Kind of the open filesystem object.
  WASIFilesystemDescriptorKind get kind => _node.kind;

  /// Directory contents, or null for a non-directory descriptor.
  WASIFilesystemDirectory? get directory => _node.directory;

  /// Host-specific type name, when available.
  String? get otherTypeName => _node.otherTypeName;

  /// Whether this object can be changed through a writable descriptor.
  bool get canMutate => _node.canMutate;

  /// Current size in bytes, including changes made through other descriptors.
  BigInt get currentSize => _node.size;

  /// Whether writes can be followed by a full integrity flush.
  bool get supportsSync =>
      kind == WASIFilesystemDescriptorKind.regularFile &&
      (_node.inMemory || _node.sync != null);

  /// Whether writes can be followed by a data flush.
  bool get supportsSyncData =>
      kind == WASIFilesystemDescriptorKind.regularFile &&
      (_node.inMemory || _node.syncData != null);

  /// Current directory contents, evaluated on demand.
  Iterable<WASIFilesystemDirectoryEntry> get entries =>
      directory!._currentEntries;

  /// Most recent metadata snapshot provided by the host.
  WASIFilesystemMetadata get metadata =>
      _node.metadata?.call() ??
      directory?._metadata?.call() ??
      WASIFilesystemMetadata(linkCount: BigInt.from(_node.links));

  /// Stable identity for comparing handles and sequencing appends.
  Object get identity => metadata.objectIdentity ?? _identity;

  /// Two unsigned words derived from identity, size and last modification.
  ({BigInt lower, BigInt upper}) get metadataHash {
    final stat = metadata;
    final id = stat.objectIdentity ?? _identity;
    final size = stat.size ?? currentSize;
    final time = stat.modificationTimeNanos ?? BigInt.from(_node.revision);
    final lower = (BigInt.from(id.hashCode) << 32) ^ size;
    final upper = (time << 4) ^ BigInt.from(kind.index + 1);
    return (lower: lower.toUnsigned(64), upper: upper.toUnsigned(64));
  }

  /// Creates a descriptor for the same object with the requested access.
  FilesystemDescriptor withFlags(Iterable<String> flags) =>
      FilesystemDescriptor._(
        guestPath,
        _node,
        Set.unmodifiable(flags),
        _identity,
      );

  /// Acquires the backing handle before installing this descriptor.
  WASIFilesystemResult open() =>
      _node.openDescriptor?.call(flags) ?? const WASIFilesystemResult.ok();

  /// Keeps the descriptor alive for one more derived stream.
  void retain() => _owners++;

  /// Releases one owner and closes the backing handle after its last use.
  void close() {
    if (--_owners == 0) _node.closeDescriptor?.call(flags);
  }

  /// Reads up to [maxBytes] bytes without changing another reader's position.
  Uint8List read(BigInt offset, int maxBytes) => _node.read(offset, maxBytes);

  /// Writes bytes at [offset] and honors the descriptor's durability flags.
  WASIFilesystemResult writeAt(BigInt offset, Uint8List data) =>
      _syncAfterWrite(_node._writeAt(offset, data));

  /// Resizes the file and applies any requested integrity flush.
  WASIFilesystemResult setSize(BigInt size) =>
      _syncAfterWrite(_node._setSizeTo(size));

  WASIFilesystemResult _syncAfterWrite(WASIFilesystemResult result) {
    if (!result.isOk) return result;
    if (flags.contains('file-integrity-sync')) return sync();
    if (flags.contains('data-integrity-sync')) return syncData();
    return result;
  }

  /// Applies the specified timestamp changes to the backing object.
  WASIFilesystemResult setTimes(WASIFilesystemTimestampUpdate update) {
    if (!canMutate) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    if (!update.hasChanges) return const WASIFilesystemResult.ok();
    if (directory case final dir?) return dir._setTimesTo(update);
    return _node.setTimes?.call(update) ??
        const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
  }

  /// Passes a file access hint to the host.
  WASIFilesystemResult advise(BigInt offset, BigInt length, String advice) {
    if (offset.isNegative || length.isNegative) {
      return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
    }
    return _node.advise?.call(offset, length, advice) ?? _node._durability;
  }

  /// Flushes pending file data.
  WASIFilesystemResult syncData() =>
      _node.syncData?.call() ?? _node._durability;

  /// Flushes pending data and metadata.
  WASIFilesystemResult sync() => _node.sync?.call() ?? _node._durability;

  /// Creates a child directory.
  WASIFilesystemResult createDirectory(String name) =>
      directory!._createDirectoryAt(name);

  /// Removes an empty child directory.
  WASIFilesystemResult removeDirectory(String name) =>
      directory!._removeDirectoryAt(name);

  /// Unlinks a file or symbolic link.
  WASIFilesystemResult unlinkFile(String name) =>
      directory!._unlinkFileAt(name);

  /// Creates a symbolic link under this directory.
  WASIFilesystemResult symlink(String target, String name) =>
      directory!._symlinkAt(target, name);

  /// Reads the stored link target without following it.
  WASIFilesystemReadLinkResult readLink(String name) =>
      directory!._readLinkAt(name);

  /// Adds a hard link to an existing object.
  WASIFilesystemResult link(
    String name,
    FilesystemDescriptor target,
    String newName,
  ) => directory!._linkAt(name, target.directory!, newName);

  /// Moves a directory entry while preserving existing handles.
  WASIFilesystemResult rename(
    String name,
    FilesystemDescriptor target,
    String newName,
  ) => directory!._renameAt(name, target.directory!, newName);

  /// Creates a child file and resolves it for opening.
  ({FilesystemDescriptor? descriptor, WASIFilesystemResult result}) createFile(
    String name,
  ) {
    final created = directory!._createFileAt(name);
    return (
      descriptor: created.result.isOk ? _child(created.entry!) : null,
      result: created.result,
    );
  }
}
