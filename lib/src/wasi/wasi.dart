import 'preview1/common/wasi.dart';
import 'preview2/component_host.dart';
import 'preview3/component_host.dart';

/// Selects a host by the guest's binary format and WASI version.
abstract final class WASI {
  /// Creates a [WASIPreview1Host] for a Core module.
  static const preview1 = WASIPreview1Host.new;

  /// Creates a [WASIPreview2ComponentHost] for a command or HTTP proxy.
  static const preview2 = WASIPreview2ComponentHost.new;

  /// Creates a [WASIPreview3ComponentHost] for a command or HTTP service.
  static const preview3 = WASIPreview3ComponentHost.new;
}
