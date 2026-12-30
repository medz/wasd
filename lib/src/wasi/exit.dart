import '../wasm/host_control_flow.dart';

/// The guest requested process termination.
final class WASIExit implements WasmHostControlFlowException {
  /// Creates a termination signal containing the guest's [statusCode].
  const WASIExit(this.statusCode);

  /// Guest process exit code.
  final int statusCode;

  /// Whether the command completed successfully.
  bool get isSuccess => statusCode == 0;

  @override
  String toString() => 'WASIExit($statusCode)';
}
