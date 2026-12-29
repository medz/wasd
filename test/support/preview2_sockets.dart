import 'dart:async';
import 'dart:typed_data';

import 'package:wasd/wasi.dart';
import 'package:wasd/wasm.dart';

WasmComponentValueData enumValue(String label, int index) =>
    WasmComponentValueData(
      kind: WasmComponentValueDataKind.enumeration,
      rawBytes: Uint8List(0),
      label: label,
      index: index,
    );

WasmComponentValueData integer(Object value) => WasmComponentValueData(
  kind: WasmComponentValueDataKind.integer,
  rawBytes: Uint8List(0),
  integer: value,
);

WasmComponentValueData tuple(List<WasmComponentValueData> items) =>
    WasmComponentValueData(
      kind: WasmComponentValueDataKind.tuple,
      rawBytes: Uint8List(0),
      items: items,
    );

WasmComponentValueData recordValue(List<WasmComponentValueData> items) =>
    WasmComponentValueData(
      kind: WasmComponentValueDataKind.record,
      rawBytes: Uint8List(0),
      items: items,
    );

WasmComponentValueData variant(
  String label,
  int index,
  WasmComponentValueData value,
) => WasmComponentValueData(
  kind: WasmComponentValueDataKind.variant,
  rawBytes: Uint8List(0),
  label: label,
  index: index,
  associatedValue: value,
);

WasmComponentValueData listValue(List<WasmComponentValueData> items) =>
    WasmComponentValueData(
      kind: WasmComponentValueDataKind.list,
      rawBytes: Uint8List(0),
      items: items,
    );

WasmComponentValueData none() => WasmComponentValueData(
  kind: WasmComponentValueDataKind.option,
  rawBytes: Uint8List(0),
  index: 0,
  label: 'none',
  isSome: false,
);

WasmComponentValueData some(WasmComponentValueData value) =>
    WasmComponentValueData(
      kind: WasmComponentValueDataKind.option,
      rawBytes: Uint8List(0),
      index: 1,
      label: 'some',
      isSome: true,
      associatedValue: value,
    );

WasmComponentValueData ipv4SocketAddress({
  required int port,
  int a = 127,
  int b = 0,
  int c = 0,
  int d = 1,
}) => variant(
  'ipv4',
  0,
  recordValue(<WasmComponentValueData>[
    integer(port),
    tuple(<WasmComponentValueData>[
      integer(a),
      integer(b),
      integer(c),
      integer(d),
    ]),
  ]),
);

WasmComponentValueData ipv6SocketAddress({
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
  recordValue(<WasmComponentValueData>[
    integer(port),
    integer(flowInfo),
    tuple(<WasmComponentValueData>[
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

WasmComponentValueData outgoingDatagram(
  WasmComponentValueData remoteAddress, {
  List<int> data = const <int>[],
}) => recordValue(<WasmComponentValueData>[
  listValue(<WasmComponentValueData>[for (final byte in data) integer(byte)]),
  remoteAddress,
]);

int resultHandle(WasmComponentValueData result) =>
    (result.associatedValue!.integer! as num).toInt();

(int, int) resultPair(WasmComponentValueData result) {
  final tuple = result.associatedValue!;
  return (
    (tuple.items[0].integer! as num).toInt(),
    (tuple.items[1].integer! as num).toInt(),
  );
}

(int, int, int) resultTriple(WasmComponentValueData result) {
  final tuple = result.associatedValue!;
  return (
    (tuple.items[0].integer! as num).toInt(),
    (tuple.items[1].integer! as num).toInt(),
    (tuple.items[2].integer! as num).toInt(),
  );
}

String? resultError(WasmComponentValueData result) {
  if (result.isOk ?? result.index == 0) {
    return null;
  }
  return result.associatedValue?.label;
}

Future<WasmComponentValueData> finishTcpConnect(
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
      as WasmComponentValueData;
}

Future<WasmComponentValueData> finishUdpBind(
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
      as WasmComponentValueData;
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
