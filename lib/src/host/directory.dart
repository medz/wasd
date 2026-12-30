/// Resolves the identity of a directory held by an open host descriptor.
abstract interface class DirectoryIdentity {
  /// True while the host path still identifies the originally granted object.
  bool get isCurrent;
}

/// In-memory directories have no underlying path that can be replaced.
bool isCurrentDirectory(Object? context) =>
    context is! DirectoryIdentity || context.isCurrent;
