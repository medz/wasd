import 'dart:typed_data';

import 'filesystem.dart';

/// Metadata from one path or descriptor snapshot, before WASI version mapping.
final class HostStat {
  /// Collects the fields supplied by a single native query.
  const HostStat({
    required this.device,
    required this.inode,
    required this.linkCount,
    required this.size,
    required this.accessTimeNanos,
    required this.modificationTimeNanos,
    this.statusChangeTimeNanos,
  });

  /// Volume or device containing this file.
  final BigInt device;

  /// File index within [device].
  final BigInt inode;

  /// Number of names still pointing to this object.
  final BigInt linkCount;

  /// Length in bytes when the host reports a nonnegative size.
  final BigInt? size;

  /// Last access in nanoseconds since the Unix epoch.
  final BigInt accessTimeNanos;

  /// Last content modification in Unix nanoseconds.
  final BigInt modificationTimeNanos;

  /// Last metadata change if reported by the host.
  final BigInt? statusChangeTimeNanos;

  /// Identity shared by hard links.
  String get objectIdentity => '$device:$inode';

  /// Signed view of the low 64 inode bits.
  int get inodeBits => inode.toSigned(64).toInt();
}

/// A system descriptor. Offsets and guest rights belong to the caller.
abstract interface class HostFile {
  /// Reads the latest metadata of the open object.
  HostStat? get stat;

  /// Size in bytes.
  int get length;

  /// Reads into [target] at the given file offset.
  int read(Uint8List target, int start, int end, int offset);

  /// Writes from [source] at the given file offset.
  int write(Uint8List source, int start, int end, int offset);

  /// Changes the length of the open file.
  void truncate(int size);

  /// Updates the timestamps of the open file, preserving omitted fields.
  bool setTimes(BigInt? access, BigInt? modification);

  /// Flushes changes before returning.
  void flush({bool dataOnly = false});

  /// Releases the file descriptor.
  void close();
}

/// A host error before translation into a guest errno.
final class FileFailure implements Exception {
  /// Preserves the host failure category across platform backends.
  const FileFailure(this.error);

  /// The cause of the failure.
  final WASIFilesystemError error;
}
