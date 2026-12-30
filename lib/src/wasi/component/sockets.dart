import 'dart:typed_data';

import '../../component/model.dart';
import '../../host/sockets.dart';
import 'values.dart' as wit;

/// Encodes an IP address family.
ComponentValueData socketFamilyData(WASIIpAddressFamily family) =>
    wit.enumData(family.name, family.index);

/// Shared IP representation of the WASI sockets interfaces.
extension IpValue on WASIIpAddress {
  ComponentValueData get _tuple =>
      wit.tuple([for (final part in parts) wit.integerData(part)]);

  /// Encodes the address variant.
  ComponentValueData toWit() => wit.variant(family.name, family.index, _tuple);
}

/// Shared endpoint representation of the WASI sockets interfaces.
extension SocketValue on WASIIpSocketAddress {
  /// Encodes the endpoint variant, including IPv6 flow and scope metadata.
  ComponentValueData toWit() {
    final ipv6 = family == WASIIpAddressFamily.ipv6;
    return wit.variant(
      family.name,
      family.index,
      wit.record([
        wit.integerData(port),
        if (ipv6) wit.integerData(flowInfo),
        address._tuple,
        if (ipv6) wit.integerData(scopeId),
      ]),
    );
  }
}

/// Reads the tagged address family.
WASIIpAddressFamily? socketFamily(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.enumeration) {
    return null;
  }
  if (value.label == 'ipv4' || (value.label == null && value.index == 0)) {
    return WASIIpAddressFamily.ipv4;
  }
  if (value.label == 'ipv6' || (value.label == null && value.index == 1)) {
    return WASIIpAddressFamily.ipv6;
  }
  return null;
}

/// Decodes a socket endpoint, checking tuple lengths and integer bounds.
WASIIpSocketAddress? socketAddress(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.variant ||
      value.associatedValue == null) {
    return null;
  }
  final record = value.associatedValue!;
  if (record.kind != ComponentValueDataKind.record) return null;
  if (value.label == 'ipv4' || (value.label == null && value.index == 0)) {
    if (record.items.length != 2) return null;
    final port = _int(record.items[0]);
    final parts = _tupleInts(record.items[1], 4, 0xff);
    if (port == null || port < 0 || port > 0xffff || parts == null) return null;
    return WASIIpSocketAddress.ipv4(
      port: port,
      a: parts[0],
      b: parts[1],
      c: parts[2],
      d: parts[3],
    );
  }
  if (value.label == 'ipv6' || (value.label == null && value.index == 1)) {
    if (record.items.length != 4) return null;
    final port = _int(record.items[0]);
    final flowInfo = _int(record.items[1]);
    final parts = _tupleInts(record.items[2], 8, 0xffff);
    final scopeId = _int(record.items[3]);
    if (port == null ||
        port < 0 ||
        port > 0xffff ||
        flowInfo == null ||
        flowInfo < 0 ||
        flowInfo > 0xffffffff ||
        parts == null ||
        scopeId == null ||
        scopeId < 0 ||
        scopeId > 0xffffffff) {
      return null;
    }
    return WASIIpSocketAddress.ipv6(
      port: port,
      a: parts[0],
      b: parts[1],
      c: parts[2],
      d: parts[3],
      e: parts[4],
      f: parts[5],
      g: parts[6],
      h: parts[7],
      flowInfo: flowInfo,
      scopeId: scopeId,
    );
  }
  return null;
}

/// Distinguishes a missing endpoint from an invalid option or address.
({bool valid, WASIIpSocketAddress? address}) optionalSocketAddress(
  Object? value,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.option) {
    return (valid: false, address: null);
  }
  final isSome = wit.optionIsSome(value);
  if (!isSome) {
    return (valid: true, address: null);
  }
  final address = socketAddress(value.associatedValue);
  return address == null
      ? (valid: false, address: null)
      : (valid: true, address: address);
}

int? _int(ComponentValueData value) {
  if (value.kind != ComponentValueDataKind.integer) return null;
  return switch (value.integer) {
    int n => n,
    BigInt n when !n.isNegative && n.bitLength <= 32 => n.toInt(),
    _ => null,
  };
}

List<int>? _tupleInts(Object? value, int count, int max) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.tuple ||
      value.items.length != count) {
    return null;
  }
  final result = <int>[];
  for (final item in value.items) {
    final part = _int(item);
    if (part == null || part < 0 || part > max) return null;
    result.add(part);
  }
  return result;
}

/// Decodes a datagram payload, returning null for malformed input.

Uint8List? datagramBytes(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.list) {
    return null;
  }
  final result = Uint8List(value.items.length);
  var i = 0;
  for (final item in value.items) {
    final byte = _int(item);
    if (byte == null || byte < 0 || byte > 0xff) return null;
    result[i++] = byte;
  }
  return result;
}
