import 'dart:convert';
import 'dart:typed_data';

/// Decoded `PeerDiscovery` payload returned by a RustDesk desktop/mobile host
/// in response to a UDP port 21119 LAN discovery ping.
class LanDiscoveryPong {
  final String mac;
  final String id;
  final String username;
  final String hostname;
  final String platform;
  final String misc;

  const LanDiscoveryPong({
    required this.mac,
    required this.id,
    required this.username,
    required this.hostname,
    required this.platform,
    required this.misc,
  });

  @override
  String toString() {
    return 'LanDiscoveryPong(id: $id, hostname: $hostname, username: $username, platform: $platform, mac: $mac)';
  }
}

const int _kRendezvousFieldPeerDiscovery = 22;
const int _kWireTypeVarint = 0;
const int _kWireTypeFixed64 = 1;
const int _kWireTypeLengthDelimited = 2;
const int _kWireTypeFixed32 = 5;

void _writeVarint(BytesBuilder out, int value) {
  var v = value;
  while (v >= 0x80) {
    out.addByte((v & 0x7F) | 0x80);
    v >>= 7;
  }
  out.addByte(v & 0x7F);
}

void _writeStringField(BytesBuilder out, int fieldNumber, String value) {
  if (value.isEmpty) return;
  final bytes = utf8.encode(value);
  _writeVarint(out, (fieldNumber << 3) | _kWireTypeLengthDelimited);
  _writeVarint(out, bytes.length);
  out.add(bytes);
}

/// Encodes a RustDesk-compatible `RendezvousMessage { peer_discovery: PeerDiscovery { cmd: "ping", id } }`.
Uint8List encodeDiscoveryPing({String id = ''}) {
  final inner = BytesBuilder(copy: false);
  _writeStringField(inner, 1, 'ping');
  _writeStringField(inner, 3, id);
  final innerBytes = inner.toBytes();

  final outer = BytesBuilder(copy: false);
  _writeVarint(
      outer, (_kRendezvousFieldPeerDiscovery << 3) | _kWireTypeLengthDelimited);
  _writeVarint(outer, innerBytes.length);
  outer.add(innerBytes);
  return outer.toBytes();
}

/// Encodes a `PeerDiscovery` pong packet (useful for testing and diagnostics).
Uint8List encodeDiscoveryPong({
  required String id,
  String mac = '',
  String username = '',
  String hostname = '',
  String platform = '',
  String misc = '',
}) {
  final inner = BytesBuilder(copy: false);
  _writeStringField(inner, 1, 'pong');
  _writeStringField(inner, 2, mac);
  _writeStringField(inner, 3, id);
  _writeStringField(inner, 4, username);
  _writeStringField(inner, 5, hostname);
  _writeStringField(inner, 6, platform);
  _writeStringField(inner, 7, misc);
  final innerBytes = inner.toBytes();

  final outer = BytesBuilder(copy: false);
  _writeVarint(
      outer, (_kRendezvousFieldPeerDiscovery << 3) | _kWireTypeLengthDelimited);
  _writeVarint(outer, innerBytes.length);
  outer.add(innerBytes);
  return outer.toBytes();
}

class _ProtobufReader {
  final Uint8List data;
  int offset = 0;

  _ProtobufReader(this.data);

  bool get hasMore => offset < data.length;

  int? readVarint() {
    var result = 0;
    var shift = 0;
    while (offset < data.length) {
      final byte = data[offset++];
      result |= (byte & 0x7F) << shift;
      if ((byte & 0x80) == 0) {
        return result;
      }
      shift += 7;
      if (shift >= 64) {
        return null;
      }
    }
    return null;
  }

  Uint8List? readBytes() {
    final len = readVarint();
    if (len == null || len < 0 || offset + len > data.length) {
      return null;
    }
    final slice = Uint8List.sublistView(data, offset, offset + len);
    offset += len;
    return slice;
  }

  bool skipField(int wireType) {
    switch (wireType) {
      case _kWireTypeVarint:
        return readVarint() != null;
      case _kWireTypeFixed64:
        if (offset + 8 > data.length) return false;
        offset += 8;
        return true;
      case _kWireTypeLengthDelimited:
        return readBytes() != null;
      case _kWireTypeFixed32:
        if (offset + 4 > data.length) return false;
        offset += 4;
        return true;
      default:
        return false;
    }
  }
}

/// Decodes a `RendezvousMessage` UDP response. Returns a [LanDiscoveryPong] only
/// when the payload is a valid `PeerDiscovery` with `cmd == "pong"`.
LanDiscoveryPong? decodeDiscoveryPong(Uint8List bytes) {
  if (bytes.isEmpty) return null;
  final outer = _ProtobufReader(bytes);
  Uint8List? discoveryBytes;

  while (outer.hasMore) {
    final tag = outer.readVarint();
    if (tag == null || tag <= 0) return null;
    final fieldNumber = tag >> 3;
    final wireType = tag & 0x07;
    if (fieldNumber == _kRendezvousFieldPeerDiscovery &&
        wireType == _kWireTypeLengthDelimited) {
      discoveryBytes = outer.readBytes();
      if (discoveryBytes == null) return null;
    } else {
      if (!outer.skipField(wireType)) return null;
    }
  }

  if (discoveryBytes == null) return null;

  final inner = _ProtobufReader(discoveryBytes);
  var cmd = '';
  var mac = '';
  var id = '';
  var username = '';
  var hostname = '';
  var platform = '';
  var misc = '';

  while (inner.hasMore) {
    final tag = inner.readVarint();
    if (tag == null || tag <= 0) return null;
    final fieldNumber = tag >> 3;
    final wireType = tag & 0x07;
    if (wireType == _kWireTypeLengthDelimited &&
        fieldNumber >= 1 &&
        fieldNumber <= 7) {
      final strBytes = inner.readBytes();
      if (strBytes == null) return null;
      String value;
      try {
        value = utf8.decode(strBytes);
      } catch (_) {
        return null;
      }
      switch (fieldNumber) {
        case 1:
          cmd = value;
          break;
        case 2:
          mac = value;
          break;
        case 3:
          id = value;
          break;
        case 4:
          username = value;
          break;
        case 5:
          hostname = value;
          break;
        case 6:
          platform = value;
          break;
        case 7:
          misc = value;
          break;
      }
    } else {
      if (!inner.skipField(wireType)) return null;
    }
  }

  if (cmd != 'pong') return null;
  return LanDiscoveryPong(
    mac: mac,
    id: id,
    username: username,
    hostname: hostname,
    platform: platform,
    misc: misc,
  );
}

/// Builds a 102-byte Wake-on-LAN magic packet (`6x 0xFF` + `16x MAC`) from a
/// `:` or `-` delimited or compact 12-hex MAC string. Returns `null` if invalid.
Uint8List? buildWolMagicPacket(String mac) {
  final cleaned = mac.trim().replaceAll(':', '').replaceAll('-', '');
  if (!RegExp(r'^[0-9a-fA-F]{12}$').hasMatch(cleaned)) {
    return null;
  }
  final macBytes = Uint8List(6);
  for (var i = 0; i < 6; i++) {
    macBytes[i] = int.parse(cleaned.substring(i * 2, i * 2 + 2), radix: 16);
  }
  final packet = Uint8List(102);
  for (var i = 0; i < 6; i++) {
    packet[i] = 0xFF;
  }
  for (var rep = 0; rep < 16; rep++) {
    packet.setRange(6 + rep * 6, 12 + rep * 6, macBytes);
  }
  return packet;
}
