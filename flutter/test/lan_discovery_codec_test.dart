import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_hbb/mobile/lan/lan_discovery_codec.dart';
import 'package:flutter_hbb/mobile/lan/lan_host.dart';
import 'package:flutter_hbb/mobile/lan/lan_scanner_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('lan_discovery_codec', () {
    test('encodeDiscoveryPing produces exact protobuf wire bytes without id', () {
      final bytes = encodeDiscoveryPing();
      expect(
        bytes,
        Uint8List.fromList([
          0xB2, 0x01, // field 22 (peer_discovery), wire type 2
          0x06, // length 6
          0x0A, 0x04, 0x70, 0x69, 0x6E, 0x67, // field 1 = "ping"
        ]),
      );
    });

    test('encodeDiscoveryPing includes id when provided and decodeDiscoveryPong rejects ping', () {
      final ping = encodeDiscoveryPing(id: '123456789');
      expect(ping.length, greaterThan(9));
      expect(decodeDiscoveryPong(ping), isNull);
    });

    test('decodeDiscoveryPong decodes ASCII and Chinese UTF-8 fields', () {
      final bytes = encodeDiscoveryPong(
        id: '987654321',
        mac: 'aa:bb:cc:dd:ee:ff',
        username: '张三',
        hostname: 'AI工作站-Win11',
        platform: 'Windows',
        misc: 'direct',
      );
      final pong = decodeDiscoveryPong(bytes);
      expect(pong, isNotNull);
      expect(pong!.id, '987654321');
      expect(pong.mac, 'aa:bb:cc:dd:ee:ff');
      expect(pong.username, '张三');
      expect(pong.hostname, 'AI工作站-Win11');
      expect(pong.platform, 'Windows');
      expect(pong.misc, 'direct');
    });

    test('decodeDiscoveryPong skips unknown protobuf fields cleanly', () {
      final base = encodeDiscoveryPong(
        id: '111222333',
        hostname: 'MacBookPro',
        platform: 'macOS',
      );
      // Prepend outer field 1 varint (0x08 0x2A), fixed32 field 2 (0x15 + 4 bytes),
      // and append outer fixed64 field 3 (0x19 + 8 bytes).
      final wrapped = Uint8List.fromList([
        0x08, 0x2A,
        0x15, 0x01, 0x02, 0x03, 0x04,
        ...base,
        0x19, 1, 2, 3, 4, 5, 6, 7, 8,
      ]);
      final pong = decodeDiscoveryPong(wrapped);
      expect(pong, isNotNull);
      expect(pong!.id, '111222333');
      expect(pong.hostname, 'MacBookPro');
      expect(pong.platform, 'macOS');
    });

    test('decodeDiscoveryPong returns null for truncated or invalid payloads', () {
      expect(decodeDiscoveryPong(Uint8List(0)), isNull);
      expect(decodeDiscoveryPong(Uint8List.fromList([0xB2, 0x01, 0x10, 0x0A])), isNull);
      expect(decodeDiscoveryPong(Uint8List.fromList([0xFF, 0xFF])), isNull);
      // Invalid UTF-8 inside cmd field
      expect(
        decodeDiscoveryPong(Uint8List.fromList([0xB2, 0x01, 0x04, 0x0A, 0x02, 0xFF, 0xFE])),
        isNull,
      );
    });

    test('buildWolMagicPacket handles colon, hyphen, compact, and invalid MACs', () {
      final p1 = buildWolMagicPacket('AA:BB:CC:11:22:33');
      final p2 = buildWolMagicPacket('aa-bb-cc-11-22-33');
      final p3 = buildWolMagicPacket('aabbcc112233');
      expect(p1, isNotNull);
      expect(p1!.length, 102);
      expect(p1, equals(p2));
      expect(p1, equals(p3));
      expect(p1.sublist(0, 6), equals([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]));
      expect(p1.sublist(6, 12), equals([0xAA, 0xBB, 0xCC, 0x11, 0x22, 0x33]));
      expect(p1.sublist(96, 102), equals([0xAA, 0xBB, 0xCC, 0x11, 0x22, 0x33]));

      expect(buildWolMagicPacket(''), isNull);
      expect(buildWolMagicPacket('AA:BB:CC'), isNull);
      expect(buildWolMagicPacket('GG:HH:II:JJ:KK:LL'), isNull);
    });
  });

  group('lan_host', () {
    test('parseLanHostPlatform identifies Windows, macOS, Linux, and unknown', () {
      expect(parseLanHostPlatform('Windows'), LanHostPlatform.windows);
      expect(parseLanHostPlatform('Windows 11'), LanHostPlatform.windows);
      expect(parseLanHostPlatform('Mac OS'), LanHostPlatform.macos);
      expect(parseLanHostPlatform('Darwin'), LanHostPlatform.macos);
      expect(parseLanHostPlatform('Ubuntu'), LanHostPlatform.linux);
      expect(parseLanHostPlatform(''), LanHostPlatform.unknown);
    });

    test('LanHost JSON round-trip preserves persisted fields', () {
      const host = LanHost(
        key: 'id:123456',
        ip: '192.168.1.88',
        port: 21118,
        rustdeskId: '123456',
        hostname: 'DEV-PC',
        username: 'alice',
        platform: 'Windows',
        mac: 'aa:bb:cc:dd:ee:ff',
        alias: 'AI工作站',
        note: '主力机',
        pinned: true,
        manuallyAdded: false,
        lastConnectedAt: 1700000000000,
      );
      final restored = LanHost.fromJson(host.toJson());
      expect(restored.key, host.key);
      expect(restored.ip, host.ip);
      expect(restored.port, 21118);
      expect(restored.rustdeskId, host.rustdeskId);
      expect(restored.alias, 'AI工作站');
      expect(restored.pinned, isTrue);
      expect(restored.lastConnectedAt, 1700000000000);
      expect(restored.directTarget, '192.168.1.88');
    });

    test('mergeDiscoveredHost updates DHCP IP while keeping alias, pin, and history', () {
      final existing = [
        const LanHost(
          key: 'id:900100200',
          ip: '192.168.1.10',
          port: 21118,
          rustdeskId: '900100200',
          hostname: 'OLD-NAME',
          platform: 'Windows',
          alias: 'Win11 AI开发机',
          note: 'GPU 4090',
          pinned: true,
          manuallyAdded: true,
          lastConnectedAt: 12345,
        ),
      ];
      final discovered = const LanHost(
        key: 'id:900100200',
        ip: '192.168.1.99',
        port: 21118,
        rustdeskId: '900100200',
        hostname: 'NEW-NAME',
        username: 'dev',
        platform: 'Windows',
        mac: '11:22:33:44:55:66',
        discoveredOnline: true,
        directPortOpen: true,
        latencyMs: 3,
      );
      final merged = mergeDiscoveredHost(existing, discovered);
      expect(merged.length, 1);
      final h = merged.first;
      expect(h.ip, '192.168.1.99');
      expect(h.hostname, 'NEW-NAME');
      expect(h.alias, 'Win11 AI开发机');
      expect(h.note, 'GPU 4090');
      expect(h.pinned, isTrue);
      expect(h.manuallyAdded, isTrue);
      expect(h.lastConnectedAt, 12345);
      expect(h.status, LanHostStatus.directReady);
      expect(h.latencyMs, 3);
    });

    test('compareLanHosts sorts pinned -> directReady -> needsDirectAccess -> offline -> recent', () {
      final hosts = [
        const LanHost(key: '1', ip: '192.168.1.10', alias: 'Z-Offline'),
        const LanHost(
          key: '2',
          ip: '192.168.1.11',
          alias: 'NeedDirect',
          discoveredOnline: true,
        ),
        const LanHost(
          key: '3',
          ip: '192.168.1.12',
          alias: 'ReadyOld',
          directPortOpen: true,
          lastConnectedAt: 100,
        ),
        const LanHost(
          key: '4',
          ip: '192.168.1.13',
          alias: 'ReadyNew',
          directPortOpen: true,
          lastConnectedAt: 500,
        ),
        const LanHost(
          key: '5',
          ip: '192.168.1.14',
          alias: 'PinnedOffline',
          pinned: true,
        ),
      ]..sort(compareLanHosts);

      expect(
        hosts.map((h) => h.key).toList(),
        equals(['5', '4', '3', '2', '1']),
      );
    });

    test('LanHostStore saves and loads hosts atomically', () async {
      final tempDir = await Directory.systemTemp.createTemp('landesk_test_');
      try {
        final store = LanHostStore(
          fileResolver: () async => File('${tempDir.path}/hosts.json'),
        );
        expect(await store.load(), isEmpty);

        const sample = [
          LanHost(
            key: 'addr:192.168.1.50:21118',
            ip: '192.168.1.50',
            alias: 'Mac办公本',
            platform: 'macOS',
            pinned: true,
            manuallyAdded: true,
          ),
        ];
        await store.save(sample);
        final loaded = await store.load();
        expect(loaded.length, 1);
        expect(loaded.first.alias, 'Mac办公本');
        expect(loaded.first.osPlatform, LanHostPlatform.macos);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('parseLanSubnetPrefix normalizes CIDR, wildcard, 3-octet, and 4-octet inputs', () {
      expect(parseLanSubnetPrefix('192.168.10.0/24'), '192.168.10');
      expect(parseLanSubnetPrefix('192.168.10.55/24'), '192.168.10');
      expect(parseLanSubnetPrefix('192.168.10'), '192.168.10');
      expect(parseLanSubnetPrefix('192.168.10.'), '192.168.10');
      expect(parseLanSubnetPrefix('192.168.10.*'), '192.168.10');
      expect(parseLanSubnetPrefix('10.0.5.1'), '10.0.5');
      expect(parseLanSubnetPrefix('172.16.2.0/24'), '172.16.2');
      expect(formatSubnetCidr('192.168.10'), '192.168.10.0/24');

      // Invalid or disallowed ranges
      expect(parseLanSubnetPrefix(''), isNull);
      expect(parseLanSubnetPrefix('127.0.0.1'), isNull);
      expect(parseLanSubnetPrefix('0.0.0.0/24'), isNull);
      expect(parseLanSubnetPrefix('224.0.0.1'), isNull);
      expect(parseLanSubnetPrefix('192.168.300.0/24'), isNull);
      expect(parseLanSubnetPrefix('192.168'), isNull);
      expect(parseLanSubnetPrefix('192.168.1.0/99'), isNull);
    });

    test('parseLanSubnetPrefixes splits mixed separators and deduplicates', () {
      final parsed = parseLanSubnetPrefixes(
        '192.168.10.0/24, 10.0.1.*；192.168.10.99\n172.16.8 invalid',
      );
      expect(parsed, equals(['192.168.10', '10.0.1', '172.16.8']));
    });

    test('LanSubnetStore saves and loads custom subnets atomically', () async {
      final tempDir = await Directory.systemTemp.createTemp('neodesk_subnet_test_');
      try {
        final store = LanSubnetStore(
          fileResolver: () async => File('${tempDir.path}/subnets.json'),
        );
        expect(await store.load(), isEmpty);
        await store.save(['192.168.10', '10.0.1']);
        expect(await store.load(), equals(['192.168.10', '10.0.1']));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('pruneOfflineHosts removes only non-pinned non-manual offline hosts', () {
      const hosts = [
        LanHost(key: '1', ip: '192.168.1.10', directPortOpen: true),
        LanHost(key: '2', ip: '192.168.1.11', pinned: true),
        LanHost(key: '3', ip: '192.168.1.12', manuallyAdded: true),
        LanHost(key: '4', ip: '192.168.1.13'), // auto-discovered offline zombie
      ];
      final pruned = pruneOfflineHosts(hosts);
      expect(pruned.map((h) => h.key).toList(), equals(['1', '2', '3']));
    });

    test('LanHostStore backs up corrupted JSON file to .bak before returning empty', () async {
      final tempDir = await Directory.systemTemp.createTemp('neodesk_corrupt_test_');
      try {
        final target = File('${tempDir.path}/hosts.json');
        await target.writeAsString('{corrupt json!!!');
        final store = LanHostStore(fileResolver: () async => target);
        expect(await store.load(), isEmpty);
        final bak = File('${target.path}.bak');
        expect(await bak.exists(), isTrue);
        expect(await bak.readAsString(), '{corrupt json!!!');
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
