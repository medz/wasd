import 'dart:async';
import 'dart:typed_data';

import 'package:wasd/component.dart';
import 'package:wasd/wasi.dart';

ComponentValueData enumValue(String label, int index) => ComponentValueData(
  kind: ComponentValueDataKind.enumeration,
  rawBytes: Uint8List(0),
  label: label,
  index: index,
);

ComponentValueData integer(Object value) => ComponentValueData(
  kind: ComponentValueDataKind.integer,
  rawBytes: Uint8List(0),
  integer: value,
);

ComponentValueData tuple(List<ComponentValueData> items) => ComponentValueData(
  kind: ComponentValueDataKind.tuple,
  rawBytes: Uint8List(0),
  items: items,
);

ComponentValueData recordValue(List<ComponentValueData> items) =>
    ComponentValueData(
      kind: ComponentValueDataKind.record,
      rawBytes: Uint8List(0),
      items: items,
    );

ComponentValueData variant(String label, int index, ComponentValueData value) =>
    ComponentValueData(
      kind: ComponentValueDataKind.variant,
      rawBytes: Uint8List(0),
      label: label,
      index: index,
      associatedValue: value,
    );

ComponentValueData listValue(List<ComponentValueData> items) =>
    ComponentValueData(
      kind: ComponentValueDataKind.list,
      rawBytes: Uint8List(0),
      items: items,
    );

ComponentValueData none() => ComponentValueData(
  kind: ComponentValueDataKind.option,
  rawBytes: Uint8List(0),
  index: 0,
  label: 'none',
  isSome: false,
);

ComponentValueData some(ComponentValueData value) => ComponentValueData(
  kind: ComponentValueDataKind.option,
  rawBytes: Uint8List(0),
  index: 1,
  label: 'some',
  isSome: true,
  associatedValue: value,
);

ComponentValueData ipv4SocketAddress({
  required int port,
  int a = 127,
  int b = 0,
  int c = 0,
  int d = 1,
}) => variant(
  'ipv4',
  0,
  recordValue(<ComponentValueData>[
    integer(port),
    tuple(<ComponentValueData>[integer(a), integer(b), integer(c), integer(d)]),
  ]),
);

ComponentValueData ipv6SocketAddress({
  required int port,
  int a = 0,
  int b = 0,
  int c = 0,
  int d = 0,
  int e = 0,
  int f = 0,
  int g = 0,
  int h = 1,
  int flowInfo = 0,
  int scopeId = 0,
}) => variant(
  'ipv6',
  1,
  recordValue(<ComponentValueData>[
    integer(port),
    integer(flowInfo),
    tuple(<ComponentValueData>[
      integer(a),
      integer(b),
      integer(c),
      integer(d),
      integer(e),
      integer(f),
      integer(g),
      integer(h),
    ]),
    integer(scopeId),
  ]),
);

ComponentValueData outgoingDatagram(
  ComponentValueData remoteAddress, {
  List<int> data = const <int>[],
}) => recordValue(<ComponentValueData>[
  listValue(<ComponentValueData>[for (final byte in data) integer(byte)]),
  remoteAddress,
]);

int resultHandle(ComponentValueData result) =>
    (result.associatedValue!.integer! as num).toInt();

(int, int) resultPair(ComponentValueData result) {
  final tuple = result.associatedValue!;
  return (
    (tuple.items[0].integer! as num).toInt(),
    (tuple.items[1].integer! as num).toInt(),
  );
}

(int, int, int) resultTriple(ComponentValueData result) {
  final tuple = result.associatedValue!;
  return (
    (tuple.items[0].integer! as num).toInt(),
    (tuple.items[1].integer! as num).toInt(),
    (tuple.items[2].integer! as num).toInt(),
  );
}

String? resultError(ComponentValueData result) {
  if (result.isOk ?? result.index == 0) {
    return null;
  }
  return result.associatedValue?.label;
}

Future<ComponentValueData> finishTcpConnect(
  WASIPreview2SocketsHost sockets,
  int socket,
) async {
  final pollable =
      sockets.imports['wasi:sockets/tcp@0.2.0.tcp-socket.subscribe']!(<Object?>[
            socket,
          ])!
          as int;
  final waiting = sockets
      .pollHost
      .imports['wasi:io/poll@0.2.0.pollable.block']!(<Object?>[pollable]);
  if (waiting is Future<void>) {
    await waiting;
  }
  sockets.table.dropNamed('wasi:io/poll@0.2.0.pollable', pollable);
  return sockets.imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-connect']!(
        <Object?>[socket],
      )!
      as ComponentValueData;
}

Future<ComponentValueData> finishUdpBind(
  WASIPreview2SocketsHost sockets,
  int socket,
) async {
  final pollable =
      sockets.imports['wasi:sockets/udp@0.2.0.udp-socket.subscribe']!(<Object?>[
            socket,
          ])!
          as int;
  final waiting = sockets
      .pollHost
      .imports['wasi:io/poll@0.2.0.pollable.block']!(<Object?>[pollable]);
  if (waiting is Future<void>) {
    await waiting;
  }
  sockets.table.dropNamed('wasi:io/poll@0.2.0.pollable', pollable);
  return sockets.imports['wasi:sockets/udp@0.2.0.udp-socket.finish-bind']!(
        <Object?>[socket],
      )!
      as ComponentValueData;
}

Future<void> waitUntil(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('condition did not become true');
    }
    await Future<void>.delayed(Duration.zero);
  }
}

final class TestTcpBinding implements WASITcpBinding {
  TestTcpBinding(this.localAddress);
  @override
  final WASIIpSocketAddress localAddress;
  @override
  void close() {}
}

/// In-memory byte transport used by both ends of the Preview2 socket tests.
final class TestTcpConnection implements WASITcpConnection {
  TestTcpConnection(this.localAddress, this.remoteAddress, {this.onClose});
  @override
  final WASIIpSocketAddress localAddress;
  @override
  final WASIIpSocketAddress remoteAddress;
  final void Function()? onClose;
  TestTcpConnection? peer;
  Future<void> Function(Uint8List)? _accept;
  final _done = Completer<WASISocketResult<void>>();
  final sent = <int>[];
  int receiveStops = 0;
  int sendStops = 0;
  Completer<WASISocketResult<void>>? pendingWrite;

  @override
  Future<WASISocketResult<void>> receive(
    Future<void> Function(Uint8List) accept,
  ) {
    _accept = accept;
    return _done.future;
  }

  Future<void> deliver(Uint8List bytes) => _accept!(bytes);

  @override
  FutureOr<WASISocketResult<void>> write(Uint8List bytes) {
    sent.addAll(bytes);
    if (peer case final receiver?) {
      return receiver
          .deliver(bytes)
          .then((_) => const WASISocketResult<void>.ok());
    }
    return pendingWrite?.future ?? const WASISocketResult.ok();
  }

  @override
  WASISocketResult<void> finishSend() {
    sendStops++;
    return const WASISocketResult.ok();
  }

  @override
  void closeReceive() {
    receiveStops++;
    if (!_done.isCompleted) _done.complete(const WASISocketResult.ok());
  }

  @override
  void close() {
    if (!_done.isCompleted) {
      _done.complete(const WASISocketResult.error('connection-aborted'));
    }
    onClose?.call();
  }
}
