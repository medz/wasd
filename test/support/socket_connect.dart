import 'dart:async';
import 'dart:io' as io;

final class TrackingSocketStartConnectOverrides extends io.IOOverrides {
  final Completer<io.Socket> _socket = Completer<io.Socket>();
  bool cancelled = false;

  @override
  Future<io.Socket> socketConnect(
    host,
    int port, {
    sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) => throw StateError('Expected a cancellable connection task.');

  @override
  Future<io.ConnectionTask<io.Socket>> socketStartConnect(
    host,
    int port, {
    sourceAddress,
    int sourcePort = 0,
  }) async => io.ConnectionTask.fromSocket<io.Socket>(_socket.future, () {
    cancelled = true;
    if (!_socket.isCompleted) {
      _socket.completeError(const io.SocketException('cancelled'));
    }
  });
}
