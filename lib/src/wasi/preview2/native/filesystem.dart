import '../../../host/native/filesystem.dart';
import '../filesystem.dart';

/// Dart VM-backed WASI 0.2 filesystem host.
final class WASIPreview2NativeFilesystemHost
    extends WASIPreview2FilesystemHost {
  /// Creates Preview2 filesystem preopens backed by real host directories.
  ///
  /// [preopens] maps guest paths such as `/` to host directory paths.
  WASIPreview2NativeFilesystemHost({
    required Map<String, String> preopens,
    bool canMutate = false,
    super.streamsHost,
  }) : super(preopens: nativePreopens(preopens, canMutate: canMutate));
}
