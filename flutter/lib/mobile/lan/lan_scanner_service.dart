import 'dart:async';
import 'dart:io';

import 'lan_discovery_codec.dart';

const int kRustDeskDirectPort = 21118;
const int kRustDeskDiscoveryPort = 21119;
const int kWakeOnLanPort = 9;

/// Parses flexible user subnet input (`192.168.10.0/24`, `192.168.10`,
/// `192.168.10.*`, `192.168.10.25`) into a normalized `/24` prefix (`a.b.c`).
/// Returns `null` if invalid or loopback/unspecified.
String? parseLanSubnetPrefix(String raw) {
  var text = raw.trim();
  if (text.isEmpty) return null;

  // Strip optional CIDR suffix (e.g. "/24").
  final slashIdx = text.indexOf('/');
  if (slashIdx != -1) {
    final maskStr = text.substring(slashIdx + 1).trim();
    final mask = int.tryParse(maskStr);
    if (mask == null || mask < 1 || mask > 32) return null;
    text = text.substring(0, slashIdx).trim();
  }

  // Strip trailing dot or wildcard (e.g. "192.168.10." or "192.168.10.*").
  if (text.endsWith('.*')) {
    text = text.substring(0, text.length - 2);
  } else if (text.endsWith('.')) {
    text = text.substring(0, text.length - 1);
  }

  final parts = text.split('.');
  if (parts.length != 3 && parts.length != 4) return null;

  final octets = <int>[];
  for (final p in parts) {
    final v = int.tryParse(p);
    if (v == null || v < 0 || v > 255) return null;
    octets.add(v);
  }

  // Reject loopback (127.x.x.x), unspecified (0.x.x.x), and multicast/reserved (>=224).
  if (octets[0] == 0 || octets[0] == 127 || octets[0] >= 224) {
    return null;
  }

  return '${octets[0]}.${octets[1]}.${octets[2]}';
}

/// Splits a multi-entry string (comma/space/newline/semicolon separated) into
/// unique, validated `/24` prefixes in input order.
List<String> parseLanSubnetPrefixes(String raw) {
  final tokens = raw.split(RegExp(r'[\s,;，；]+'));
  final seen = <String>{};
  final result = <String>[];
  for (final token in tokens) {
    final prefix = parseLanSubnetPrefix(token);
    if (prefix != null && seen.add(prefix)) {
      result.add(prefix);
    }
  }
  return result;
}

String formatSubnetCidr(String prefix) => '$prefix.0/24';

class LanNetworkInfo {
  final String? localIp;
  final List<String> allLocalIps;
  final List<String> broadcastAddresses;
  final String? subnetPrefix;

  const LanNetworkInfo({
    required this.localIp,
    required this.allLocalIps,
    required this.broadcastAddresses,
    required this.subnetPrefix,
  });

  bool get hasLan => localIp != null && localIp!.isNotEmpty;
}

class LanDiscoveryPongWithIp {
  final String ip;
  final LanDiscoveryPong pong;

  const LanDiscoveryPongWithIp({
    required this.ip,
    required this.pong,
  });
}

class LanPortProbeResult {
  final String ip;
  final int latencyMs;

  const LanPortProbeResult({
    required this.ip,
    required this.latencyMs,
  });
}

/// Checks the first bytes a peer sent on the direct port.
///
/// RustDesk frames every message with hbb_common's BytesCodec: the low 2 bits
/// of the first byte give the header length minus one, the little-endian
/// header shifted right by 2 is the payload length. The payload is a protobuf
/// `Message`, whose top-level fields are all oneof sub-messages, so its first
/// byte is a tag with wire type 2 (length-delimited).
///
/// Returns `true` for a plausible RustDesk frame, `false` for anything else,
/// and `null` while more bytes are needed.
bool? checkRustDeskFirstFrame(List<int> bytes) {
  if (bytes.isEmpty) return null;
  final headLen = (bytes[0] & 0x3) + 1;
  if (bytes.length < headLen + 1) return null;
  var n = 0;
  for (var i = 0; i < headLen; i++) {
    n |= bytes[i] << (8 * i);
  }
  final payloadLen = n >> 2;
  if (payloadLen < 2 || payloadLen > 1024 * 1024) return false;
  final tag = bytes[headLen];
  return tag & 0x7 == 2 && tag >> 3 != 0;
}

int _privateIpPriority(String ip) {
  final parts = ip.split('.');
  if (parts.length != 4) return 99;
  final a = int.tryParse(parts[0]) ?? -1;
  final b = int.tryParse(parts[1]) ?? -1;
  if (a == 192 && b == 168) return 0; // Standard home/office Wi-Fi LAN
  if (a == 10) return 1; // Corporate / private LAN
  if (a == 172 && b >= 16 && b <= 31) return 2; // RFC1918 172.16/12
  if (a == 100 && b >= 64 && b <= 127) return 3; // Tailscale / CGNAT
  return 10;
}

int _interfaceNamePriority(String name) {
  final lower = name.toLowerCase();
  if (lower.startsWith('wlan') ||
      lower.startsWith('wl') ||
      lower.startsWith('eth') ||
      lower.startsWith('en')) {
    return 0;
  }
  if (lower.contains('rmnet') ||
      lower.contains('ccmni') ||
      lower.contains('pdp') ||
      lower.contains('tun') ||
      lower.contains('ppp')) {
    return 5;
  }
  return 2;
}

bool _isLinkLocalOrVirtual(String ip) {
  return ip.startsWith('127.') || ip.startsWith('169.254.');
}

class LanScannerService {
  const LanScannerService();

  /// Inspects active non-loopback IPv4 interfaces on the phone to locate the
  /// most likely LAN IP, `/24` prefix, and broadcast addresses.
  Future<LanNetworkInfo> detectNetworkInfo() async {
    final candidates = <({String ip, String ifName, int score})>[];
    final allLocalIps = <String>[];
    final broadcastSet = <String>{};

    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address.trim();
          if (ip.isEmpty || _isLinkLocalOrVirtual(ip)) continue;
          allLocalIps.add(ip);

          final parts = ip.split('.');
          if (parts.length == 4) {
            final prio = _privateIpPriority(ip);
            if (prio <= 3) {
              broadcastSet.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
            }
            final score = prio * 10 + _interfaceNamePriority(iface.name);
            candidates.add((ip: ip, ifName: iface.name, score: score));
          }
        }
      }
    } catch (_) {
      // Fall back to global broadcast when interface enumeration fails.
    }

    candidates.sort((a, b) => a.score.compareTo(b.score));
    final bestIp = candidates.isNotEmpty && _privateIpPriority(candidates.first.ip) <= 3
        ? candidates.first.ip
        : (candidates.isNotEmpty ? candidates.first.ip : null);

    String? subnetPrefix;
    if (bestIp != null) {
      final parts = bestIp.split('.');
      if (parts.length == 4) {
        subnetPrefix = '${parts[0]}.${parts[1]}.${parts[2]}';
      }
    }

    // Always include global broadcast as fallback.
    broadcastSet.add('255.255.255.255');

    return LanNetworkInfo(
      localIp: bestIp,
      allLocalIps: allLocalIps,
      broadcastAddresses: broadcastSet.toList(),
      subnetPrefix: subnetPrefix,
    );
  }

  /// Sends RustDesk UDP port 21119 discovery pings and listens for pong
  /// replies, capturing each responding host's real LAN IPv4 address.
  Future<Map<String, LanDiscoveryPongWithIp>> discoverRustDeskHosts({
    String selfId = '',
    List<String> extraSubnetPrefixes = const <String>[],
    Duration timeout = const Duration(milliseconds: 1800),
    void Function(LanDiscoveryPongWithIp found)? onFound,
  }) async {
    final netInfo = await detectNetworkInfo();
    final localIpSet = netInfo.allLocalIps.toSet();
    final broadcastTargets = <String>{...netInfo.broadcastAddresses};
    for (final raw in extraSubnetPrefixes) {
      final prefix = parseLanSubnetPrefix(raw);
      if (prefix != null) {
        broadcastTargets.add('$prefix.255');
      }
    }
    final pingPayload = encodeDiscoveryPing(id: selfId);
    final results = <String, LanDiscoveryPongWithIp>{};

    RawDatagramSocket? socket;
    StreamSubscription<RawSocketEvent>? sub;
    Timer? retryTimer;
    Timer? timeoutTimer;

    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;

      final completer = Completer<void>();

      void sendBroadcast() {
        final sock = socket;
        if (sock == null) return;
        for (final bcast in broadcastTargets) {
          try {
            final target = InternetAddress(bcast);
            sock.send(pingPayload, target, kRustDeskDiscoveryPort);
          } catch (_) {}
        }
      }

      sub = socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          while (true) {
            final datagram = socket?.receive();
            if (datagram == null) break;
            final remoteIp = datagram.address.address;
            if (localIpSet.contains(remoteIp)) continue;
            final pong = decodeDiscoveryPong(datagram.data);
            if (pong == null) continue;
            if (selfId.isNotEmpty && pong.id == selfId) continue;

            final key = pong.id.isNotEmpty ? pong.id : remoteIp;
            final entry = LanDiscoveryPongWithIp(ip: remoteIp, pong: pong);
            final isNewOrUpdated = !results.containsKey(key);
            results[key] = entry;
            if (isNewOrUpdated) {
              onFound?.call(entry);
            }
          }
        },
        onError: (_) {
          if (!completer.isCompleted) completer.complete();
        },
        onDone: () {
          if (!completer.isCompleted) completer.complete();
        },
      );

      sendBroadcast();
      retryTimer = Timer(const Duration(milliseconds: 400), sendBroadcast);
      timeoutTimer = Timer(timeout, () {
        if (!completer.isCompleted) completer.complete();
      });

      await completer.future;
    } catch (_) {
      // Return whatever responses arrived before error.
    } finally {
      retryTimer?.cancel();
      timeoutTimer?.cancel();
      await sub?.cancel();
      try {
        socket?.close();
      } catch (_) {}
    }

    return results;
  }

  /// Probes whether a RustDesk direct server answers on TCP [port] (default 21118) at [ip].
  /// Returns connect latency in milliseconds, or `null` if closed, unreachable,
  /// or the port is held by something that is not RustDesk.
  ///
  /// A bare TCP connect is not enough: VPN / proxy apps in TUN mode, captive
  /// portals and some routers accept every connection, which made every IP in
  /// the subnet look like a host. A RustDesk direct server sends a framed
  /// protobuf `Message` (permissions, test delay or a login error) right after
  /// accept, so the probe waits for that first frame.
  Future<int?> probeDirectPort(
    String ip,
    int port, {
    Duration timeout = const Duration(milliseconds: 800),
    Duration handshakeTimeout = const Duration(milliseconds: 1200),
  }) async {
    final sw = Stopwatch()..start();
    Socket? sock;
    try {
      sock = await Socket.connect(ip, port, timeout: timeout);
      final latency = sw.elapsedMilliseconds;
      final buf = <int>[];
      final verdict = Completer<bool>();
      final sub = sock.listen(
        (data) {
          buf.addAll(data);
          final r = checkRustDeskFirstFrame(buf);
          if (r != null && !verdict.isCompleted) verdict.complete(r);
        },
        onError: (_) {
          if (!verdict.isCompleted) verdict.complete(false);
        },
        onDone: () {
          if (!verdict.isCompleted) verdict.complete(false);
        },
        cancelOnError: true,
      );
      final ok = await verdict.future
          .timeout(handshakeTimeout, onTimeout: () => false);
      await sub.cancel();
      return ok ? latency : null;
    } catch (_) {
      return null;
    } finally {
      try {
        sock?.destroy();
      } catch (_) {}
    }
  }

  /// Scans `.1..254` in [subnetPrefix] with bounded concurrency for TCP [port]
  /// as a fallback when routers or Windows firewalls drop UDP 21119 broadcasts.
  Future<List<String>> scanSubnetForDirectPort({
    required String subnetPrefix,
    int port = kRustDeskDirectPort,
    String? excludeIp,
    Duration probeTimeout = const Duration(milliseconds: 450),
    int concurrency = 32,
    void Function(int done, int total)? onProgress,
  }) async {
    return scanSubnetsForDirectPort(
      subnetPrefixes: <String>[subnetPrefix],
      port: port,
      excludeIps: excludeIp != null ? <String>{excludeIp} : const <String>{},
      probeTimeout: probeTimeout,
      concurrency: concurrency,
      onProgress: onProgress,
    );
  }

  /// Scans `.1..254` across one or more `/24` [subnetPrefixes] (both auto-detected
  /// Wi-Fi subnet and user-defined custom subnets) with bounded concurrency.
  Future<List<String>> scanSubnetsForDirectPort({
    required List<String> subnetPrefixes,
    int port = kRustDeskDirectPort,
    Set<String> excludeIps = const <String>{},
    Duration probeTimeout = const Duration(milliseconds: 450),
    int concurrency = 40,
    void Function(int done, int total)? onProgress,
  }) async {
    final results = await scanSubnetsForDirectPortWithLatency(
      subnetPrefixes: subnetPrefixes,
      port: port,
      excludeIps: excludeIps,
      probeTimeout: probeTimeout,
      concurrency: concurrency,
      onProgress: onProgress,
    );
    return results.map((r) => r.ip).toList(growable: false);
  }

  /// Scans `.1..254` across [subnetPrefixes] and returns both open IP and its
  /// measured connect latency so callers don't need to re-probe each IP.
  /// Progress callbacks are throttled to ~10 Hz to avoid UI jank.
  Future<List<LanPortProbeResult>> scanSubnetsForDirectPortWithLatency({
    required List<String> subnetPrefixes,
    int port = kRustDeskDirectPort,
    Set<String> excludeIps = const <String>{},
    Duration probeTimeout = const Duration(milliseconds: 450),
    int concurrency = 40,
    void Function(int done, int total)? onProgress,
  }) async {
    final uniquePrefixes = <String>[];
    final seenPrefix = <String>{};
    for (final raw in subnetPrefixes) {
      final p = parseLanSubnetPrefix(raw);
      if (p != null && seenPrefix.add(p)) {
        uniquePrefixes.add(p);
      }
    }
    if (uniquePrefixes.isEmpty) return const <LanPortProbeResult>[];

    final targets = <String>[];
    for (final prefix in uniquePrefixes) {
      for (var host = 1; host <= 254; host++) {
        final ip = '$prefix.$host';
        if (!excludeIps.contains(ip)) {
          targets.add(ip);
        }
      }
    }

    final total = targets.length;
    if (total == 0) return const <LanPortProbeResult>[];

    final found = <LanPortProbeResult>[];
    var nextIndex = 0;
    var completed = 0;
    final progressClock = Stopwatch()..start();
    var lastProgressMs = -1000;

    void emitProgress(bool force) {
      if (onProgress == null) return;
      final nowMs = progressClock.elapsedMilliseconds;
      if (force || nowMs - lastProgressMs >= 100) {
        lastProgressMs = nowMs;
        onProgress(completed, total);
      }
    }

    Future<void> worker() async {
      while (true) {
        final idx = nextIndex++;
        if (idx >= total) break;
        final ip = targets[idx];
        final latency = await probeDirectPort(ip, port, timeout: probeTimeout);
        if (latency != null) {
          found.add(LanPortProbeResult(ip: ip, latencyMs: latency));
        }
        completed++;
        emitProgress(completed == total);
      }
    }

    final workerCount = concurrency.clamp(1, total);
    await Future.wait(List.generate(workerCount, (_) => worker()));
    emitProgress(true);
    return found;
  }

  /// Broadcasts a Wake-on-LAN magic packet for [mac] across LAN broadcast addresses.
  Future<bool> sendWakeOnLan(String mac) async {
    final packet = buildWolMagicPacket(mac);
    if (packet == null) return false;

    final netInfo = await detectNetworkInfo();
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      var sentAny = false;
      for (final bcast in netInfo.broadcastAddresses) {
        try {
          final sent = socket.send(packet, InternetAddress(bcast), kWakeOnLanPort);
          if (sent > 0) sentAny = true;
        } catch (_) {}
      }
      return sentAny;
    } catch (_) {
      return false;
    } finally {
      try {
        socket?.close();
      } catch (_) {}
    }
  }
}
