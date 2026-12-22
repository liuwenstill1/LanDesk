import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/lan/lan_desktop_host_panel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LanHostNetworkHelper', () {
    test('parseDirectPort falls back to 21118 for empty or invalid values', () {
      expect(LanHostNetworkHelper.parseDirectPort(''), 21118);
      expect(LanHostNetworkHelper.parseDirectPort('abc'), 21118);
      expect(LanHostNetworkHelper.parseDirectPort('0'), 21118);
      expect(LanHostNetworkHelper.parseDirectPort('-10'), 21118);
      expect(LanHostNetworkHelper.parseDirectPort('70000'), 21118);
      expect(LanHostNetworkHelper.parseDirectPort('21118'), 21118);
      expect(LanHostNetworkHelper.parseDirectPort('22118'), 22118);
    });

    test('formatConnectTarget hides default 21118 and keeps custom ports', () {
      expect(
        LanHostNetworkHelper.formatConnectTarget('192.168.1.20', 21118),
        '192.168.1.20',
      );
      expect(
        LanHostNetworkHelper.formatConnectTarget('192.168.1.20', 22118),
        '192.168.1.20:22118',
      );
      expect(LanHostNetworkHelper.formatConnectTarget('', 21118), '');
    });

    test('sortCandidates ranks physical LAN adapters above virtual/Docker/VPN',
        () {
      final sorted = LanHostNetworkHelper.sortCandidates(const [
        LanLocalAddress(ip: '127.0.0.1', interfaceName: 'lo'),
        LanLocalAddress(ip: '172.17.0.1', interfaceName: 'docker0'),
        LanLocalAddress(ip: '100.64.0.5', interfaceName: 'utun3'),
        LanLocalAddress(ip: '192.168.1.42', interfaceName: 'en0'),
        LanLocalAddress(ip: '192.168.1.42', interfaceName: 'en1'),
        LanLocalAddress(ip: '10.0.0.8', interfaceName: 'Ethernet'),
      ]);

      final ips = sorted.map((e) => e.ip).toList();
      expect(ips.length, 4);
      expect(ips.take(2).toList(), ['192.168.1.42', '10.0.0.8']);
      expect(ips.skip(2).toSet(), {'172.17.0.1', '100.64.0.5'});
      expect(ips, isNot(contains('127.0.0.1')));
    });

    test('sortCandidates drops proxy fake-IP TUN addresses (198.18/15)', () {
      final ips = LanHostNetworkHelper.sortCandidates(const [
        LanLocalAddress(ip: '198.18.0.1', interfaceName: 'utun4'),
        LanLocalAddress(ip: '192.168.31.247', interfaceName: 'en0'),
      ]).map((e) => e.ip).toList();
      expect(ips, ['192.168.31.247']);
    });
  });

  group('LAN-only direct server default option', () {
    test('kOptionDirectServer defaults to enabled when unset', () {
      expect(option2bool(kOptionDirectServer, ''), isTrue);
      expect(option2bool(kOptionDirectServer, 'Y'), isTrue);
      expect(option2bool(kOptionDirectServer, 'N'), isFalse);
      expect(bool2option(kOptionDirectServer, true), 'Y');
      expect(bool2option(kOptionDirectServer, false), 'N');
    });
  });
}
