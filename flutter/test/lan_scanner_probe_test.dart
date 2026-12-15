import 'dart:io';

import 'package:flutter_hbb/mobile/lan/lan_scanner_service.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ServerSocket> _serve(List<int>? greeting) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((client) {
    if (greeting != null) client.add(greeting);
  });
  return server;
}

void main() {
  const scanner = LanScannerService();
  const quick = Duration(milliseconds: 300);

  test('port that accepts but is not RustDesk is not reported as a host',
      () async {
    final silent = await _serve(null);
    final http = await _serve('HTTP/1.1 400 Bad Request\r\n\r\n'.codeUnits);
    addTearDown(silent.close);
    addTearDown(http.close);

    expect(
      await scanner.probeDirectPort('127.0.0.1', silent.port,
          handshakeTimeout: quick),
      isNull,
    );
    expect(
      await scanner.probeDirectPort('127.0.0.1', http.port,
          handshakeTimeout: quick),
      isNull,
    );
  });

  test('RustDesk direct server greeting is reported as a host', () async {
    // BytesCodec 1-byte header (len 4 << 2) + Message{test_delay(5): {time: 1}}.
    final rustdesk = await _serve(<int>[4 << 2, 0x2A, 0x02, 0x08, 0x01]);
    addTearDown(rustdesk.close);

    expect(
      await scanner.probeDirectPort('127.0.0.1', rustdesk.port,
          handshakeTimeout: quick),
      isNotNull,
    );
  });
}
