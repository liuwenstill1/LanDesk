import 'dart:async';
import 'dart:io';

import 'lan_discovery_codec.dart';

const int kRustDeskDirectPort = 21118;
const int kRustDeskDiscoveryPort = 21119;
const int kWakeOnLanPort = 9;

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
    Duration timeout = const Duration(milliseconds: 1800),
    void Function(LanDiscoveryPongWithIp found)? onFound,
  }) async {
    final netInfo = await detectNetworkInfo();
    final localIpSet = netInfo.allLocalIps.toSet();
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
        for (final bcast in netInfo.broadcastAddresses) {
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

  /// Probes whether TCP [port] (default 21118) accepts connections on [ip].
  /// Returns round-trip connect latency in milliseconds, or `null` if closed/unreachable.
  Future<int?> probeDirectPort(
    String ip,
    int port, {
    Duration timeout = const Duration(milliseconds: 800),
  }) async {
    final sw = Stopwatch()..start();
    Socket? sock;
    try {
      sock = await Socket.connect(ip, port, timeout: timeout);
      sw.stop();
      return sw.elapsedMilliseconds;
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
    final targets = <String>[];
    for (var host = 1; host <= 254; host++) {
      final ip = '$subnetPrefix.$host';
      if (ip != excludeIp) {
        targets.add(ip);
      }
    }

    final total = targets.length;
    final found = <String>[];
    var nextIndex = 0;
    var completed = 0;

    Future<void> worker() async {
      while (true) {
        final idx = nextIndex++;
        if (idx >= total) break;
        final ip = targets[idx];
        final latency = await probeDirectPort(ip, port, timeout: probeTimeout);
        if (latency != null) {
          found.add(ip);
        }
        completed++;
        onProgress?.call(completed, total);
      }
    }

    final workerCount = concurrency.clamp(1, total);
    await Future.wait(List.generate(workerCount, (_) => worker()));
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
