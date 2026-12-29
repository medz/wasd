/// Exact Preview2 package versions, in export preference order.
final preview2Versions = List<String>.unmodifiable([
  for (var patch = 12; patch >= 0; patch--) '0.2.$patch',
]);

/// Exact Preview3 package versions, in export preference order.
const preview3Versions = ['0.3.2', '0.3.1', '0.3.0'];

/// Bind the baseline callbacks to their compatible package versions.
/// Preserve explicitly versioned imports and unstable interfaces verbatim.
Map<String, T> versionedImports<T>(
  List<String> versions,
  Map<String, T> imports,
) {
  final baseline = '@${versions.last}.';
  return Map.unmodifiable({
    for (final entry in imports.entries)
      if (entry.key.contains(baseline) &&
          !entry.key.startsWith('wasi:clocks/timezone@'))
        for (final version in versions.take(versions.length - 1))
          entry.key.replaceFirst(baseline, '@$version.'): entry.value,
    ...imports,
  });
}
