import '../../../host/native/filesystem.dart';
import '../filesystem.dart';

/// Dart VM-backed WASI 0.3 filesystem host.
final class WASIPreview3NativeFilesystemHost
    extends WASIPreview3FilesystemHost {
  /// Creates Preview3 filesystem preopens backed by real host directories.
  ///
  /// [preopens] maps guest paths such as `/` to host directory paths.
  WASIPreview3NativeFilesystemHost({
    required Map<String, String> preopens,
    bool canMutate = false,
    super.table,
  }) : super(preopens: nativePreopens(preopens, canMutate: canMutate));
}
