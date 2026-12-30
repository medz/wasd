/// Native HTTP adapters for embedders supplying a `dart:io` client.
/// For the default transports, grant access through `package:wasd/wasi.dart`.
library;

export 'src/wasi/preview2/native/http.dart' show WASIPreview2NativeHttpHost;
export 'src/wasi/preview3/native/http.dart' show WASIPreview3NativeHttpHost;
