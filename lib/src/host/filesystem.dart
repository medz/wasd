import 'dart:convert';
import 'dart:typed_data';

import 'directory.dart';

part 'filesystem/descriptor.dart';
part 'filesystem/paths.dart';

/// Supplies the current entries for a filesystem directory.
typedef WASIFilesystemDirectoryEntriesProvider =
    Iterable<WASIFilesystemDirectoryEntry> Function();

/// Resolves one child entry by name without forcing a full directory scan.
typedef WASIFilesystemDirectoryEntryResolver =
    WASIFilesystemDirectoryEntry? Function(String name);

/// Reads at most [maxBytes] regular-file bytes starting at [offset].
typedef WASIFilesystemFileChunkProvider =
    Uint8List Function(BigInt offset, int maxBytes);

/// Supplies the current byte length for a regular file.
typedef WASIFilesystemFileSizeProvider = BigInt Function();

/// Supplies current descriptor metadata for stat operations.
typedef WASIFilesystemMetadataProvider = WASIFilesystemMetadata Function();

/// Writes regular-file bytes starting at byte [offset].
typedef WASIFilesystemFileWriteCallback =
    WASIFilesystemResult Function(BigInt offset, Uint8List bytes);

/// Changes the byte length of a regular file.
typedef WASIFilesystemFileSetSizeCallback =
    WASIFilesystemResult Function(BigInt size);

/// Applies advisory information to a regular-file region.
typedef WASIFilesystemFileAdviseCallback =
    WASIFilesystemResult Function(BigInt offset, BigInt length, String advice);

/// Flushes regular-file data or metadata to its backing store.
typedef WASIFilesystemFileSyncCallback = WASIFilesystemResult Function();

/// Acquires host resources for one opened descriptor.
typedef WASIFilesystemFileOpenCallback =
    WASIFilesystemResult Function(Set<String> flags);

/// Releases host resources owned by one descriptor.
typedef WASIFilesystemFileCloseCallback = void Function(Set<String> flags);

/// Updates access and modification timestamps for one filesystem object.
typedef WASIFilesystemSetTimesCallback =
    WASIFilesystemResult Function(WASIFilesystemTimestampUpdate update);

/// Mutates one child entry inside a directory.
typedef WASIFilesystemDirectoryMutationCallback =
    WASIFilesystemResult Function(String name);

/// Creates and returns one regular-file entry inside a directory.
typedef WASIFilesystemDirectoryFileCreateCallback =
    WASIFilesystemDirectoryEntry? Function(String name);

/// Links one child from this directory into [targetDirectory].
typedef WASIFilesystemDirectoryLinkCallback =
    WASIFilesystemResult Function(
      String oldName,
      WASIFilesystemDirectory targetDirectory,
      String newName,
    );

/// Renames one child from this directory into [targetDirectory].
typedef WASIFilesystemDirectoryRenameCallback =
    WASIFilesystemResult Function(
      String oldName,
      WASIFilesystemDirectory targetDirectory,
      String newName,
    );

/// Creates a symbolic link entry.
typedef WASIFilesystemDirectorySymlinkCallback =
    WASIFilesystemResult Function(String target, String linkName);

/// Reads a symbolic link target for a child entry.
typedef WASIFilesystemDirectoryReadLinkCallback =
    WASIFilesystemReadLinkResult Function(String name);

/// Filesystem errors in the order defined by WASI 0.3. The final would-block
/// case is specific to 0.2, where it appears after access.
enum WASIFilesystemError {
  /// Host permission denied.
  access('access'),

  /// Operation is already in progress or completed.
  already('already'),

  /// Descriptor is invalid or no longer owned.
  badDescriptor('bad-descriptor'),

  /// Resource is busy.
  busy('busy'),

  /// Operation would deadlock.
  deadlock('deadlock'),

  /// Storage quota was exceeded.
  quota('quota'),

  /// Target already exists.
  exist('exist'),

  /// File size exceeds a host or filesystem limit.
  fileTooLarge('file-too-large'),

  /// A path is not valid in the host filesystem encoding.
  illegalByteSequence('illegal-byte-sequence'),

  /// Operation remains in progress.
  inProgress('in-progress'),

  /// Operation was interrupted.
  interrupted('interrupted'),

  /// Invalid path, offset, or argument.
  invalid('invalid'),

  /// Host I/O failure.
  io('io'),

  /// A directory was used where a regular file was required.
  isDirectory('is-directory'),

  /// A symbolic-link resolution cycle was detected.
  loop('loop'),

  /// Object has too many hard links.
  tooManyLinks('too-many-links'),

  /// Message or record is too large.
  messageSize('message-size'),

  /// Path name exceeds a host or filesystem limit.
  nameTooLong('name-too-long'),

  /// No suitable device is available.
  noDevice('no-device'),

  /// Target path does not exist.
  noEntry('no-entry'),

  /// No lock is available.
  noLock('no-lock'),

  /// Host memory is insufficient.
  insufficientMemory('insufficient-memory'),

  /// The backing store has insufficient free space.
  insufficientSpace('insufficient-space'),

  /// A non-directory was used where a directory was required.
  notDirectory('not-directory'),

  /// Directory removal targeted a non-empty directory.
  notEmpty('not-empty'),

  /// Resource state cannot be recovered.
  notRecoverable('not-recoverable'),

  /// Operation is not supported by the host backing store.
  unsupported('unsupported'),

  /// Target is not a terminal.
  noTty('no-tty'),

  /// Referenced device does not exist.
  noSuchDevice('no-such-device'),

  /// The host cannot represent the requested value.
  overflow('overflow'),

  /// Path escaped the permitted preopen tree.
  notPermitted('not-permitted'),

  /// Stream peer closed its pipe.
  pipe('pipe'),

  /// Descriptor or backing store is read-only.
  readOnly('read-only'),

  /// Seek target is invalid.
  invalidSeek('invalid-seek'),

  /// Executable text file is busy.
  textFileBusy('text-file-busy'),

  /// The source and destination are on different filesystems.
  crossDevice('cross-device'),

  /// The host supplied a failure without a more specific error code.
  other('other'),

  /// Operation would block.
  wouldBlock('would-block');

  const WASIFilesystemError(this.errorCode);

  /// Symbolic WASI error code.
  final String errorCode;
}

/// Result of a filesystem operation with no return value.
final class WASIFilesystemResult {
  /// Creates a successful result.
  const WASIFilesystemResult.ok() : error = null, otherMessage = null;

  /// Reports a filesystem failure.
  const WASIFilesystemResult.error(WASIFilesystemError code)
    : error = code,
      otherMessage = null;

  /// Reports an unclassified host failure with an optional diagnostic.
  const WASIFilesystemResult.other([this.otherMessage])
    : error = WASIFilesystemError.other;

  /// Failure reported by the operation, or null on success.
  final WASIFilesystemError? error;

  /// Diagnostic for an unclassified failure.
  final String? otherMessage;

  /// Whether the operation succeeded.
  bool get isOk => error == null;
}

/// Timestamp update requested by WASI filesystem operations.
final class WASIFilesystemTimestampUpdate {
  /// Creates a timestamp update.
  const WASIFilesystemTimestampUpdate({
    this.accessTimeNanos,
    this.modificationTimeNanos,
  });

  /// New access timestamp in nanoseconds since the Unix epoch, or null to keep
  /// the existing value.
  final BigInt? accessTimeNanos;

  /// New modification timestamp in nanoseconds since the Unix epoch, or null to
  /// keep the existing value.
  final BigInt? modificationTimeNanos;

  /// Whether either timestamp should change.
  bool get hasChanges =>
      accessTimeNanos != null || modificationTimeNanos != null;
}

/// Metadata returned by WASI filesystem stat operations.
final class WASIFilesystemMetadata {
  /// Creates descriptor metadata.
  const WASIFilesystemMetadata({
    this.linkCount,
    this.size,
    this.objectIdentity,
    this.accessTimeNanos,
    this.modificationTimeNanos,
    this.statusChangeTimeNanos,
  });

  /// Number of hard links, or null when the backing store cannot report it.
  final BigInt? linkCount;

  /// Current byte size, or null to use the descriptor's existing size provider.
  final BigInt? size;

  /// Host-specific object identity used for `descriptor.is-same-object`.
  final String? objectIdentity;

  /// Access timestamp in nanoseconds since the Unix epoch.
  final BigInt? accessTimeNanos;

  /// Modification timestamp in nanoseconds since the Unix epoch.
  final BigInt? modificationTimeNanos;

  /// Status-change timestamp in nanoseconds since the Unix epoch.
  final BigInt? statusChangeTimeNanos;
}

/// Result returned by filesystem readlink callbacks.
final class WASIFilesystemReadLinkResult {
  /// Creates a successful readlink result with [target].
  const WASIFilesystemReadLinkResult.ok(String value)
    : target = value,
      error = null;

  /// Creates a failed readlink result with a WASI filesystem [error].
  const WASIFilesystemReadLinkResult.error(WASIFilesystemError code)
    : error = code,
      target = null;

  /// Symbolic link target on success.
  final String? target;

  /// WASI filesystem error reported by the operation, or null on success.
  final WASIFilesystemError? error;

  /// Whether the operation succeeded.
  bool get isOk => error == null;
}

/// Filesystem object kind, in the order defined by WASI 0.3.
enum WASIFilesystemDescriptorKind {
  /// Block-device descriptor.
  blockDevice('block-device'),

  /// Character-device descriptor.
  characterDevice('character-device'),

  /// Directory descriptor.
  directory('directory'),

  /// FIFO descriptor.
  fifo('fifo'),

  /// Symbolic-link descriptor.
  symbolicLink('symbolic-link'),

  /// Regular-file descriptor.
  regularFile('regular-file'),

  /// Socket descriptor.
  socket('socket'),

  /// Host-specific descriptor kind.
  other('other');

  const WASIFilesystemDescriptorKind(this.label);

  /// File kind in the host interface.
  final String label;
}

/// Directory contents exposed through a WASI filesystem preopen.
final class WASIFilesystemDirectory {
  /// Creates a directory model with stable [entries].
  WASIFilesystemDirectory({
    Iterable<WASIFilesystemDirectoryEntry> entries =
        const <WASIFilesystemDirectoryEntry>[],
    this.canMutate = false,
    this.mutationContext,
    WASIFilesystemMetadataProvider? metadata,
    WASIFilesystemDirectoryMutationCallback? createDirectory,
    WASIFilesystemDirectoryFileCreateCallback? createFile,
    WASIFilesystemDirectoryLinkCallback? link,
    WASIFilesystemDirectoryRenameCallback? rename,
    WASIFilesystemDirectorySymlinkCallback? symlink,
    WASIFilesystemDirectoryReadLinkCallback? readLink,
    WASIFilesystemSetTimesCallback? setTimes,
    WASIFilesystemDirectoryMutationCallback? removeDirectory,
    WASIFilesystemDirectoryMutationCallback? unlinkFile,
    bool? createdFileCanMutate,
    bool? createdFileSupportsSync,
    bool? createdFileSupportsSyncData,
  }) : _entries = {for (final entry in entries) entry.name: entry},
       createdFileSupportsSync = createdFileSupportsSync ?? createFile == null,
       createdFileSupportsSyncData =
           createdFileSupportsSyncData ?? createFile == null,
       createdFileCanMutate = createdFileCanMutate ?? canMutate,
       _entriesProvider = null,
       _entryResolver = null,
       _metadata = metadata,
       _createDirectory = createDirectory,
       _createFile = createFile,
       _link = link,
       _rename = rename,
       _symlink = symlink,
       _readLink = readLink,
       _setTimes = setTimes,
       _removeDirectory = removeDirectory,
       _unlinkFile = unlinkFile;

  /// Creates a directory whose contents are loaded from callbacks.
  WASIFilesystemDirectory.dynamic({
    required WASIFilesystemDirectoryEntriesProvider entries,
    WASIFilesystemDirectoryEntryResolver? resolveEntry,
    this.canMutate = false,
    this.mutationContext,
    WASIFilesystemMetadataProvider? metadata,
    WASIFilesystemDirectoryMutationCallback? createDirectory,
    WASIFilesystemDirectoryFileCreateCallback? createFile,
    WASIFilesystemDirectoryLinkCallback? link,
    WASIFilesystemDirectoryRenameCallback? rename,
    WASIFilesystemDirectorySymlinkCallback? symlink,
    WASIFilesystemDirectoryReadLinkCallback? readLink,
    WASIFilesystemSetTimesCallback? setTimes,
    WASIFilesystemDirectoryMutationCallback? removeDirectory,
    WASIFilesystemDirectoryMutationCallback? unlinkFile,
    bool? createdFileCanMutate,
    this.createdFileSupportsSync = false,
    this.createdFileSupportsSyncData = false,
  }) : _entries = {},
       createdFileCanMutate = createdFileCanMutate ?? canMutate,
       _entriesProvider = entries,
       _entryResolver = resolveEntry,
       _metadata = metadata,
       _createDirectory = createDirectory,
       _createFile = createFile,
       _link = link,
       _rename = rename,
       _symlink = symlink,
       _readLink = readLink,
       _setTimes = setTimes,
       _removeDirectory = removeDirectory,
       _unlinkFile = unlinkFile;

  /// Entries returned by `descriptor.read-directory`.
  List<WASIFilesystemDirectoryEntry> get entries =>
      List<WASIFilesystemDirectoryEntry>.unmodifiable(_currentEntries);

  /// Whether descriptors opened for this directory can request mutation flags.
  final bool canMutate;

  /// Whether files created by this directory can be opened for mutation.
  final bool createdFileCanMutate;

  /// Whether files created by this directory support `sync`.
  final bool createdFileSupportsSync;

  /// Whether files created by this directory support `sync-data`.
  final bool createdFileSupportsSyncData;

  /// Opaque host-specific context available to mutation callbacks.
  final Object? mutationContext;

  final Map<String, WASIFilesystemDirectoryEntry> _entries;
  final WASIFilesystemDirectoryEntriesProvider? _entriesProvider;
  final WASIFilesystemDirectoryEntryResolver? _entryResolver;
  final WASIFilesystemMetadataProvider? _metadata;
  final WASIFilesystemDirectoryMutationCallback? _createDirectory;
  final WASIFilesystemDirectoryFileCreateCallback? _createFile;
  final WASIFilesystemDirectoryLinkCallback? _link;
  final WASIFilesystemDirectoryRenameCallback? _rename;
  final WASIFilesystemDirectorySymlinkCallback? _symlink;
  final WASIFilesystemDirectoryReadLinkCallback? _readLink;
  final WASIFilesystemSetTimesCallback? _setTimes;
  final WASIFilesystemDirectoryMutationCallback? _removeDirectory;
  final WASIFilesystemDirectoryMutationCallback? _unlinkFile;

  Iterable<WASIFilesystemDirectoryEntry> get _currentEntries =>
      _entriesProvider?.call() ?? _entries.values;

  WASIFilesystemDirectoryEntry? _entryNamed(String name) {
    final resolver = _entryResolver;
    if (resolver != null) {
      return resolver(name);
    }
    if (_entriesProvider == null) return _entries[name];
    for (final entry in _currentEntries) {
      if (entry.name == name) {
        return entry;
      }
    }
    return null;
  }

  WASIFilesystemResult _createDirectoryAt(String name) {
    if (!canMutate) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    if (!_isSimplePathSegment(name)) {
      return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
    }
    final callback = _createDirectory;
    if (callback != null) {
      return callback(name);
    }
    if (_entriesProvider != null) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    if (_entryNamed(name) != null) {
      return const WASIFilesystemResult.error(WASIFilesystemError.exist);
    }
    _entries[name] = WASIFilesystemDirectoryEntry.directory(
      name,
      directory: WASIFilesystemDirectory(canMutate: canMutate),
    );
    return const WASIFilesystemResult.ok();
  }

  ({WASIFilesystemDirectoryEntry? entry, WASIFilesystemResult result})
  _createFileAt(String name) {
    if (!canMutate) {
      return (
        entry: null,
        result: const WASIFilesystemResult.error(WASIFilesystemError.readOnly),
      );
    }
    if (!_isSimplePathSegment(name)) {
      return (
        entry: null,
        result: const WASIFilesystemResult.error(WASIFilesystemError.invalid),
      );
    }
    if (_entryNamed(name) != null) {
      return (
        entry: null,
        result: const WASIFilesystemResult.error(WASIFilesystemError.exist),
      );
    }
    final callback = _createFile;
    if (callback != null) {
      final entry = callback(name);
      if (entry == null) {
        return (
          entry: null,
          result: const WASIFilesystemResult.error(WASIFilesystemError.io),
        );
      }
      return (entry: entry, result: const WASIFilesystemResult.ok());
    }
    if (_entriesProvider != null) {
      return (
        entry: null,
        result: const WASIFilesystemResult.error(WASIFilesystemError.readOnly),
      );
    }
    final entry = WASIFilesystemDirectoryEntry.regularFile(
      name,
      canMutate: canMutate,
    );
    _entries[name] = entry;
    return (entry: entry, result: const WASIFilesystemResult.ok());
  }

  WASIFilesystemResult _removeDirectoryAt(String name) {
    if (!canMutate) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    if (!_isSimplePathSegment(name)) {
      return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
    }
    final entry = _entryNamed(name);
    if (entry == null) {
      return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
    }
    if (entry.kind != WASIFilesystemDescriptorKind.directory) {
      return const WASIFilesystemResult.error(WASIFilesystemError.notDirectory);
    }
    if (entry.directory!._currentEntries.isNotEmpty) {
      return const WASIFilesystemResult.error(WASIFilesystemError.notEmpty);
    }
    final callback = _removeDirectory;
    if (callback != null) {
      return callback(name);
    }
    if (_entriesProvider != null) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    _entries.remove(name);
    entry._node.links--;
    return const WASIFilesystemResult.ok();
  }

  WASIFilesystemResult _setTimesTo(WASIFilesystemTimestampUpdate update) {
    if (!canMutate) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    if (!update.hasChanges) {
      return const WASIFilesystemResult.ok();
    }
    final callback = _setTimes;
    if (callback != null) {
      return callback(update);
    }
    return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
  }

  WASIFilesystemResult _linkAt(
    String oldName,
    WASIFilesystemDirectory targetDirectory,
    String newName,
  ) {
    if (!targetDirectory.canMutate) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    if (!_isSimplePathSegment(oldName) || !_isSimplePathSegment(newName)) {
      return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
    }
    final callback = _link;
    if (callback != null) {
      return callback(oldName, targetDirectory, newName);
    }
    return _moveOrLink(oldName, targetDirectory, newName, move: false);
  }

  WASIFilesystemResult _renameAt(
    String oldName,
    WASIFilesystemDirectory targetDirectory,
    String newName,
  ) {
    if (!canMutate || !targetDirectory.canMutate) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    if (identical(this, targetDirectory) && oldName == newName) {
      return _entryNamed(oldName) == null
          ? const WASIFilesystemResult.error(WASIFilesystemError.noEntry)
          : const WASIFilesystemResult.ok();
    }
    return _rename?.call(oldName, targetDirectory, newName) ??
        _moveOrLink(oldName, targetDirectory, newName, move: true);
  }

  WASIFilesystemResult _moveOrLink(
    String oldName,
    WASIFilesystemDirectory target,
    String newName, {
    required bool move,
  }) {
    if (_entriesProvider != null || target._entriesProvider != null) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    final entry = _entries[oldName];
    if (entry == null) {
      return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
    }
    if (entry.directory case final directory?) {
      if (!move) {
        return const WASIFilesystemResult.error(
          WASIFilesystemError.notPermitted,
        );
      }
      if (directory._contains(target)) {
        return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
      }
    }
    if (target._entries.containsKey(newName)) {
      return const WASIFilesystemResult.error(WASIFilesystemError.exist);
    }
    if (move) {
      _entries.remove(oldName);
    } else {
      entry._node.links++;
    }
    target._entries[newName] = WASIFilesystemDirectoryEntry._(
      newName,
      entry._node,
    );
    return const WASIFilesystemResult.ok();
  }

  // Follow the actual in-memory tree, including aliases mounted at other
  // preopens. Symbolic links do not introduce directory ownership.
  bool _contains(WASIFilesystemDirectory target) {
    final pending = [this];
    final visited = <WASIFilesystemDirectory>{};
    while (pending.isNotEmpty) {
      final directory = pending.removeLast();
      if (identical(directory, target)) return true;
      if (!visited.add(directory)) continue;
      for (final entry in directory._entries.values) {
        if (entry.directory case final child?) pending.add(child);
      }
    }
    return false;
  }

  WASIFilesystemResult _symlinkAt(String target, String linkName) {
    if (!canMutate) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    if (target.contains('\u0000') || !_isSimplePathSegment(linkName)) {
      return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
    }
    final callback = _symlink;
    if (callback != null) {
      return callback(target, linkName);
    }
    if (_entriesProvider != null) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    if (_entryNamed(linkName) != null) {
      return const WASIFilesystemResult.error(WASIFilesystemError.exist);
    }
    _entries[linkName] = WASIFilesystemDirectoryEntry.symbolicLink(
      linkName,
      target: target,
    );
    return const WASIFilesystemResult.ok();
  }

  WASIFilesystemReadLinkResult _readLinkAt(String name) {
    if (!_isSimplePathSegment(name)) {
      return const WASIFilesystemReadLinkResult.error(
        WASIFilesystemError.invalid,
      );
    }
    final callback = _readLink;
    if (callback != null) {
      return callback(name);
    }
    final entry = _entryNamed(name);
    if (entry == null) {
      return const WASIFilesystemReadLinkResult.error(
        WASIFilesystemError.noEntry,
      );
    }
    final target = entry._linkTarget;
    if (entry.kind != WASIFilesystemDescriptorKind.symbolicLink ||
        target == null) {
      return const WASIFilesystemReadLinkResult.error(
        WASIFilesystemError.invalid,
      );
    }
    return WASIFilesystemReadLinkResult.ok(target);
  }

  WASIFilesystemResult _unlinkFileAt(String name) {
    if (!canMutate) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    if (!_isSimplePathSegment(name)) {
      return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
    }
    final entry = _entryNamed(name);
    if (entry == null) {
      return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
    }
    if (entry.kind == WASIFilesystemDescriptorKind.directory) {
      return const WASIFilesystemResult.error(WASIFilesystemError.isDirectory);
    }
    final callback = _unlinkFile;
    if (callback != null) {
      return callback(name);
    }
    if (_entriesProvider != null) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    _entries.remove(name);
    entry._node.links--;
    return const WASIFilesystemResult.ok();
  }
}

/// A name in a directory. Renaming an entry preserves the underlying object.
final class WASIFilesystemDirectoryEntry {
  WASIFilesystemDirectoryEntry._(this.name, this._node);

  /// Creates a special file.
  factory WASIFilesystemDirectoryEntry.special(
    String name, {
    required WASIFilesystemDescriptorKind kind,
    BigInt? size,
    String? otherTypeName,
    WASIFilesystemMetadataProvider? metadata,
  }) {
    if (kind == WASIFilesystemDescriptorKind.directory ||
        kind == WASIFilesystemDescriptorKind.symbolicLink ||
        kind == WASIFilesystemDescriptorKind.regularFile) {
      throw ArgumentError.value(kind, 'kind', 'Expected a special file');
    }
    return WASIFilesystemDirectoryEntry._(
      name,
      _Node(
        kind,
        fixedSize: size,
        otherTypeName: otherTypeName,
        metadata: metadata,
      ),
    );
  }

  /// Creates a directory.
  factory WASIFilesystemDirectoryEntry.directory(
    String name, {
    WASIFilesystemDirectory? directory,
    WASIFilesystemMetadataProvider? metadata,
    WASIFilesystemFileOpenCallback? openDescriptor,
    WASIFilesystemFileCloseCallback? closeDescriptor,
  }) {
    final contents = directory ?? WASIFilesystemDirectory();
    return WASIFilesystemDirectoryEntry._(
      name,
      _Node(
        WASIFilesystemDescriptorKind.directory,
        directory: contents,
        canMutate: contents.canMutate,
        metadata: metadata,
        openDescriptor: openDescriptor,
        closeDescriptor: closeDescriptor,
      ),
    );
  }

  /// Creates a symbolic link.
  WASIFilesystemDirectoryEntry.symbolicLink(
    String name, {
    required String target,
    WASIFilesystemMetadataProvider? metadata,
  }) : this._(
         name,
         _Node(
           WASIFilesystemDescriptorKind.symbolicLink,
           linkTarget: target,
           fixedSize: BigInt.from(utf8.encode(target).length),
           metadata: metadata,
         ),
       );

  /// Creates a regular file with in-memory [bytes] or a bounded [readChunk]
  /// provider and its [currentSize]. The provider receives the maximum number
  /// of bytes the guest can consume in this read.
  WASIFilesystemDirectoryEntry.regularFile(
    String name, {
    List<int> bytes = const [],
    bool canMutate = false,
    WASIFilesystemFileChunkProvider? readChunk,
    WASIFilesystemFileSizeProvider? currentSize,
    WASIFilesystemMetadataProvider? metadata,
    WASIFilesystemFileWriteCallback? writeBytes,
    WASIFilesystemFileSetSizeCallback? setSize,
    WASIFilesystemFileAdviseCallback? advise,
    WASIFilesystemFileSyncCallback? syncData,
    WASIFilesystemFileSyncCallback? sync,
    WASIFilesystemSetTimesCallback? setTimes,
    WASIFilesystemFileOpenCallback? openDescriptor,
    WASIFilesystemFileCloseCallback? closeDescriptor,
  }) : this._(
         name,
         _Node(
           WASIFilesystemDescriptorKind.regularFile,
           bytes: bytes,
           canMutate: canMutate,
           readChunk: readChunk,
           currentSize: currentSize,
           metadata: metadata,
           writeBytes: writeBytes,
           setSize: setSize,
           advise: advise,
           syncData: syncData,
           sync: sync,
           setTimes: setTimes,
           openDescriptor: openDescriptor,
           closeDescriptor: closeDescriptor,
         ),
       );

  /// Entry name relative to the containing directory.
  final String name;
  final _Node _node;

  /// The filesystem object kind.
  WASIFilesystemDescriptorKind get kind => _node.kind;

  /// Current file size.
  BigInt get size => _node.size;

  /// Directory contents, if this is a directory.
  WASIFilesystemDirectory? get directory => _node.directory;

  /// Whether descriptors may request mutation rights.
  bool get canMutate => _node.canMutate;

  /// Optional description of a host-specific file kind.
  String? get otherTypeName => _node.otherTypeName;

  /// A snapshot of the in-memory file contents.
  Uint8List get bytes => Uint8List.fromList(_node._bytes);

  String? get _linkTarget => _node.linkTarget;
}

final class _Node {
  _Node(
    this.kind, {
    this.fixedSize,
    this.directory,
    this.linkTarget,
    this.canMutate = false,
    this.otherTypeName,
    List<int> bytes = const [],
    this.readChunk,
    this.currentSize,
    this.metadata,
    this.writeBytes,
    this.setSize,
    this.advise,
    this.syncData,
    this.sync,
    this.setTimes,
    this.openDescriptor,
    this.closeDescriptor,
  }) : _bytes = bytes.isEmpty ? _empty : Uint8List.fromList(bytes);
  static final _empty = Uint8List(0);
  final WASIFilesystemDescriptorKind kind;
  final BigInt? fixedSize;
  final WASIFilesystemDirectory? directory;
  final bool canMutate;
  final String? linkTarget;
  final String? otherTypeName;
  Uint8List _bytes;
  final WASIFilesystemFileChunkProvider? readChunk;
  final WASIFilesystemFileSizeProvider? currentSize;
  final WASIFilesystemMetadataProvider? metadata;
  final WASIFilesystemFileWriteCallback? writeBytes;
  final WASIFilesystemFileSetSizeCallback? setSize;
  final WASIFilesystemFileAdviseCallback? advise;
  final WASIFilesystemFileSyncCallback? syncData;
  final WASIFilesystemFileSyncCallback? sync;
  final WASIFilesystemSetTimesCallback? setTimes;
  final WASIFilesystemFileOpenCallback? openDescriptor;
  final WASIFilesystemFileCloseCallback? closeDescriptor;

  int revision = 0;
  int links = 1;
  BigInt get size =>
      currentSize?.call() ?? fixedSize ?? BigInt.from(_bytes.length);
  bool get inMemory => readChunk == null && currentSize == null;

  Uint8List read(BigInt offset, int maxBytes) {
    final reader = readChunk;
    if (reader != null) return reader(offset, maxBytes);
    if (offset >= BigInt.from(_bytes.length)) return _empty;
    final start = offset.toInt();
    return Uint8List.sublistView(
      _bytes,
      start,
      (start + maxBytes).clamp(start, _bytes.length),
    );
  }

  WASIFilesystemResult _writeAt(BigInt offset, Uint8List data) {
    if (offset.isNegative) {
      return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
    }
    if (writeBytes case final write?) return write(offset, data);
    if (!canMutate || !inMemory) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    if (data.isEmpty) return const WASIFilesystemResult.ok();
    final end = offset + BigInt.from(data.length);
    if (end > _maxHostCollectionLength) {
      return const WASIFilesystemResult.error(WASIFilesystemError.fileTooLarge);
    }
    if (end.toInt() > _bytes.length) {
      _bytes = Uint8List(end.toInt())..setAll(0, _bytes);
    }
    _bytes.setAll(offset.toInt(), data);
    revision++;
    return const WASIFilesystemResult.ok();
  }

  WASIFilesystemResult _setSizeTo(BigInt length) {
    if (kind != WASIFilesystemDescriptorKind.regularFile) {
      return const WASIFilesystemResult.error(WASIFilesystemError.isDirectory);
    }
    if (length.isNegative) {
      return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
    }
    if (setSize case final resize?) return resize(length);
    if (!canMutate || !inMemory) {
      return const WASIFilesystemResult.error(WASIFilesystemError.readOnly);
    }
    if (length > _maxHostCollectionLength) {
      return const WASIFilesystemResult.error(WASIFilesystemError.fileTooLarge);
    }
    final size = length.toInt();
    if (size != _bytes.length) {
      _bytes = Uint8List(size)
        ..setRange(0, size.clamp(0, _bytes.length), _bytes);
      revision++;
    }
    return const WASIFilesystemResult.ok();
  }

  WASIFilesystemResult get _durability => inMemory
      ? const WASIFilesystemResult.ok()
      : const WASIFilesystemResult.error(WASIFilesystemError.unsupported);
}

final BigInt _maxHostCollectionLength = BigInt.from(0x7fffffff);
