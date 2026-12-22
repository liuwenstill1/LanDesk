import 'package:flutter_hbb/common.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('raw LAN connect errors become readable Chinese', () {
    expect(
      neoFriendlyConnectError(
          'Failed to connect to 10.0.2.9:21118: No route to host (os error 113)'),
      '无法连接 10.0.2.9:21118\n找不到这台电脑，它可能已关机、休眠，或不在同一个局域网。',
    );
    expect(
      neoFriendlyConnectError(
          'Failed to connect to 192.168.31.10: Connection refused (os error 111)'),
      startsWith('无法连接 192.168.31.10\n电脑开着'),
    );
    expect(neoFriendlyConnectError('Reset by the peer'), isNull);
  });
}
