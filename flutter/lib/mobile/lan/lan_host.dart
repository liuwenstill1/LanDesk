import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

enum LanHostPlatform { windows, macos, linux, android, unknown }

enum LanHostStatus { directReady, needsDirectAccess, offline }

LanHostPlatform parseLanHostPlatform(String raw) {
  final lower = raw.trim().toLowerCase();
  if (lower.isEmpty) return LanHostPlatform.unknown;
  if (lower.contains('android')) {
    return LanHostPlatform.android;
  }
  if (lower.contains('mac') || lower.contains('darwin') || lower.contains('osx')) {
    return LanHostPlatform.macos;
  }
  if (lower.contains('windows') || lower == 'win' || lower.startsWith('win')) {
    return LanHostPlatform.windows;
  }
  if (lower.contains('linux') ||
      lower.contains('ubuntu') ||
      lower.contains('debian') ||
      lower.contains('fedora') ||
      lower.contains('arch') ||
      lower.contains('centos') ||
      lower.contains('manjaro')) {
    return LanHostPlatform.linux;
  }
  return LanHostPlatform.unknown;
}

String lanHostPlatformLabel(LanHostPlatform p) {
  switch (p) {
    case LanHostPlatform.windows:
      return 'Windows';
    case LanHostPlatform.macos:
      return 'macOS';
    case LanHostPlatform.linux:
      return 'Linux';
    case LanHostPlatform.android:
      return 'Android';
    case LanHostPlatform.unknown:
      return '未知系统';
  }
}

class LanHost {
  final String key;
  final String ip;
  final int port;
  final String rustdeskId;
  final String hostname;
  final String username;
  final String platform;
  final String mac;
  final String alias;
  final String note;
  final bool pinned;
  final bool manuallyAdded;
  final int? lastConnectedAt;

  // Transient live scan state (not persisted)
  final bool discoveredOnline;
  final bool directPortOpen;
  final int? latencyMs;

  const LanHost({
    required this.key,
    required this.ip,
    this.port = 21118,
    this.rustdeskId = '',
    this.hostname = '',
    this.username = '',
    this.platform = '',
    this.mac = '',
    this.alias = '',
    this.note = '',
    this.pinned = false,
    this.manuallyAdded = false,
    this.lastConnectedAt,
    this.discoveredOnline = false,
    this.directPortOpen = false,
    this.latencyMs,
  });

  static String makeKey({required String ip, int port = 21118, String rustdeskId = ''}) {
    final trimmedId = rustdeskId.trim();
    if (trimmedId.isNotEmpty) {
      return 'id:$trimmedId';
    }
    return 'addr:${ip.trim()}:$port';
  }

  String get directTarget => port == 21118 ? ip : '$ip:$port';

  String get displayName {
    final a = alias.trim();
    if (a.isNotEmpty) return a;
    final h = hostname.trim();
    if (h.isNotEmpty && h.toLowerCase() != 'unknown') return h;
    if (osPlatform == LanHostPlatform.android) return 'Android 设备';
    return ip;
  }

  LanHostPlatform get osPlatform => parseLanHostPlatform(platform);

  LanHostStatus get status {
    if (directPortOpen) return LanHostStatus.directReady;
    if (discoveredOnline) return LanHostStatus.needsDirectAccess;
    return LanHostStatus.offline;
  }

  LanHost copyWith({
    String? key,
    String? ip,
    int? port,
    String? rustdeskId,
    String? hostname,
    String? username,
    String? platform,
    String? mac,
    String? alias,
    String? note,
    bool? pinned,
    bool? manuallyAdded,
    int? lastConnectedAt,
    bool clearLastConnectedAt = false,
    bool? discoveredOnline,
    bool? directPortOpen,
    int? latencyMs,
    bool clearLatencyMs = false,
  }) {
    return LanHost(
      key: key ?? this.key,
      ip: ip ?? this.ip,
      port: port ?? this.port,
      rustdeskId: rustdeskId ?? this.rustdeskId,
      hostname: hostname ?? this.hostname,
      username: username ?? this.username,
      platform: platform ?? this.platform,
      mac: mac ?? this.mac,
      alias: alias ?? this.alias,
      note: note ?? this.note,
      pinned: pinned ?? this.pinned,
      manuallyAdded: manuallyAdded ?? this.manuallyAdded,
      lastConnectedAt:
          clearLastConnectedAt ? null : (lastConnectedAt ?? this.lastConnectedAt),
      discoveredOnline: discoveredOnline ?? this.discoveredOnline,
      directPortOpen: directPortOpen ?? this.directPortOpen,
      latencyMs: clearLatencyMs ? null : (latencyMs ?? this.latencyMs),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'key': key,
      'ip': ip,
      'port': port,
      'rustdeskId': rustdeskId,
      'hostname': hostname,
      'username': username,
      'platform': platform,
      'mac': mac,
      'alias': alias,
      'note': note,
      'pinned': pinned,
      'manuallyAdded': manuallyAdded,
      'lastConnectedAt': lastConnectedAt,
    };
  }

  factory LanHost.fromJson(Map<String, dynamic> json) {
    final ip = (json['ip'] as String? ?? '').trim();
    final portRaw = json['port'];
    final port = portRaw is int
        ? portRaw
        : (int.tryParse(portRaw?.toString() ?? '') ?? 21118);
    final rustdeskId = (json['rustdeskId'] as String? ?? '').trim();
    final rawKey = (json['key'] as String? ?? '').trim();
    return LanHost(
      key: rawKey.isNotEmpty
          ? rawKey
          : makeKey(ip: ip, port: port, rustdeskId: rustdeskId),
      ip: ip,
      port: port > 0 && port <= 65535 ? port : 21118,
      rustdeskId: rustdeskId,
      hostname: json['hostname'] as String? ?? '',
      username: json['username'] as String? ?? '',
      platform: json['platform'] as String? ?? '',
      mac: json['mac'] as String? ?? '',
      alias: json['alias'] as String? ?? '',
      note: json['note'] as String? ?? '',
      pinned: json['pinned'] == true,
      manuallyAdded: json['manuallyAdded'] == true,
      lastConnectedAt: json['lastConnectedAt'] is int
          ? json['lastConnectedAt'] as int
          : int.tryParse(json['lastConnectedAt']?.toString() ?? ''),
    );
  }
}

/// Merges a newly discovered [discovered] host into [existing], matching by
/// `rustdeskId` first (if non-empty) and falling back to `ip:port`.
/// User-customized fields (`alias`, `note`, `pinned`, `manuallyAdded`,
/// `lastConnectedAt`) are preserved even if DHCP changes the host's IP.
List<LanHost> mergeDiscoveredHost(List<LanHost> existing, LanHost discovered) {
  final result = List<LanHost>.from(existing);
  int matchIndex = -1;

  if (discovered.rustdeskId.isNotEmpty) {
    matchIndex = result.indexWhere((h) => h.rustdeskId == discovered.rustdeskId);
  }
  if (matchIndex == -1) {
    matchIndex = result.indexWhere(
      (h) => h.ip == discovered.ip && h.port == discovered.port,
    );
  }

  if (matchIndex == -1) {
    result.add(discovered);
    return result;
  }

  final prev = result[matchIndex];
  final mergedId =
      discovered.rustdeskId.isNotEmpty ? discovered.rustdeskId : prev.rustdeskId;
  final mergedPort = prev.manuallyAdded ? prev.port : discovered.port;
  final mergedKey = LanHost.makeKey(
    ip: discovered.ip,
    port: mergedPort,
    rustdeskId: mergedId,
  );

  result[matchIndex] = prev.copyWith(
    key: prev.key.isNotEmpty ? prev.key : mergedKey,
    ip: discovered.ip,
    port: mergedPort,
    rustdeskId: mergedId,
    hostname: discovered.hostname.isNotEmpty ? discovered.hostname : prev.hostname,
    username: discovered.username.isNotEmpty ? discovered.username : prev.username,
    platform: discovered.platform.isNotEmpty ? discovered.platform : prev.platform,
    mac: discovered.mac.isNotEmpty ? discovered.mac : prev.mac,
    discoveredOnline: discovered.discoveredOnline || prev.discoveredOnline,
    directPortOpen: discovered.directPortOpen || prev.directPortOpen,
    latencyMs: discovered.latencyMs ?? prev.latencyMs,
  );
  return result;
}

int _statusRank(LanHostStatus status) {
  switch (status) {
    case LanHostStatus.directReady:
      return 0;
    case LanHostStatus.needsDirectAccess:
      return 1;
    case LanHostStatus.offline:
      return 2;
  }
}

/// Sorts hosts: pinned first -> online/direct-ready status -> most recently
/// connected -> alphabetical display name.
int compareLanHosts(LanHost a, LanHost b) {
  if (a.pinned != b.pinned) {
    return a.pinned ? -1 : 1;
  }
  final rankDiff = _statusRank(a.status).compareTo(_statusRank(b.status));
  if (rankDiff != 0) return rankDiff;

  final aTime = a.lastConnectedAt ?? 0;
  final bTime = b.lastConnectedAt ?? 0;
  if (aTime != bTime) {
    return bTime.compareTo(aTime);
  }

  return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
}

/// Drops entries that only exist because an older deep scan treated any open
/// TCP connect as a RustDesk host: no ID, no name, never used by the user,
/// and not confirmed by the current scan. Real hosts found by a deep scan come
/// back on the next deep scan.
List<LanHost> dropUnverifiedBareHosts(List<LanHost> hosts) {
  return hosts.where((h) {
    final bare = h.rustdeskId.isEmpty &&
        h.hostname.isEmpty &&
        h.alias.trim().isEmpty &&
        !h.manuallyAdded &&
        !h.pinned &&
        h.lastConnectedAt == null;
    return !bare || h.status != LanHostStatus.offline;
  }).toList();
}

/// Removes offline auto-discovered hosts that are neither pinned nor manually added.
List<LanHost> pruneOfflineHosts(List<LanHost> hosts) {
  return hosts
      .where((h) =>
          h.status != LanHostStatus.offline || h.pinned || h.manuallyAdded)
      .toList();
}

Future<void> _backupCorruptFile(File file) async {
  try {
    if (await file.exists()) {
      final bak = File('${file.path}.bak');
      await file.copy(bak.path);
    }
  } catch (_) {}
}

class LanHostStore {
  static Future<void> _writeQueue = Future<void>.value();
  static int _tmpCounter = 0;

  final Future<File> Function()? _fileResolver;

  const LanHostStore({Future<File> Function()? fileResolver})
      : _fileResolver = fileResolver;

  Future<File> _resolveFile() async {
    if (_fileResolver != null) {
      return _fileResolver!();
    }
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/landesk_hosts.json');
  }

  Future<List<LanHost>> load() async {
    File? file;
    try {
      file = await _resolveFile();
      if (!await file.exists()) {
        return <LanHost>[];
      }
      final content = await file.readAsString();
      if (content.trim().isEmpty) {
        return <LanHost>[];
      }
      final decoded = jsonDecode(content);
      if (decoded is! List) {
        await _backupCorruptFile(file);
        return <LanHost>[];
      }
      return decoded
          .whereType<Map>()
          .map((e) => LanHost.fromJson(Map<String, dynamic>.from(e)))
          .where((h) => h.ip.isNotEmpty)
          .toList();
    } catch (_) {
      if (file != null) {
        await _backupCorruptFile(file);
      }
      return <LanHost>[];
    }
  }

  Future<void> save(List<LanHost> hosts) {
    final snapshot = hosts.map((h) => h.toJson()).toList(growable: false);
    final next = _writeQueue.then((_) async {
      final file = await _resolveFile();
      await file.parent.create(recursive: true);
      final seq = ++_tmpCounter;
      final tmp = File('${file.path}.tmp.$seq');
      await tmp.writeAsString(jsonEncode(snapshot), flush: true);
      await tmp.rename(file.path);
    });
    _writeQueue = next.catchError((_) {});
    return next;
  }
}

/// Persists user-configured custom `/24` LAN scan subnet prefixes (e.g. `192.168.10`).
class LanSubnetStore {
  static Future<void> _writeQueue = Future<void>.value();
  static int _tmpCounter = 0;

  final Future<File> Function()? _fileResolver;

  const LanSubnetStore({Future<File> Function()? fileResolver})
      : _fileResolver = fileResolver;

  Future<File> _resolveFile() async {
    if (_fileResolver != null) {
      return _fileResolver!();
    }
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/neodesk_subnets.json');
  }

  Future<List<String>> load() async {
    File? file;
    try {
      file = await _resolveFile();
      if (!await file.exists()) {
        return <String>[];
      }
      final content = await file.readAsString();
      if (content.trim().isEmpty) {
        return <String>[];
      }
      final decoded = jsonDecode(content);
      if (decoded is! List) {
        await _backupCorruptFile(file);
        return <String>[];
      }
      return decoded
          .whereType<String>()
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } catch (_) {
      if (file != null) {
        await _backupCorruptFile(file);
      }
      return <String>[];
    }
  }

  Future<void> save(List<String> prefixes) {
    final snapshot = List<String>.from(prefixes);
    final next = _writeQueue.then((_) async {
      final file = await _resolveFile();
      await file.parent.create(recursive: true);
      final seq = ++_tmpCounter;
      final tmp = File('${file.path}.tmp.$seq');
      await tmp.writeAsString(jsonEncode(snapshot), flush: true);
      await tmp.rename(file.path);
    });
    _writeQueue = next.catchError((_) {});
    return next;
  }
}
