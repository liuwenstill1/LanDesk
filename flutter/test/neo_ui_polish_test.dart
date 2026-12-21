import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/neo_glass_theme.dart';
import 'package:flutter_hbb/mobile/lan/lan_host.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NeoDesk UI polish primitives', () {
    test('parseLanHostPlatform identifies Android and label', () {
      expect(parseLanHostPlatform('Android'), LanHostPlatform.android);
      expect(parseLanHostPlatform('android 15'), LanHostPlatform.android);
      expect(lanHostPlatformLabel(LanHostPlatform.android), 'Android');
    });

    test('LanHost.displayName avoids raw unknown hostname', () {
      const androidUnknown = LanHost(
        key: 'addr:192.168.31.205:21118',
        ip: '192.168.31.205',
        hostname: 'unknown',
        platform: 'Android',
      );
      expect(androidUnknown.displayName, 'Android 设备');

      const genericUnknown = LanHost(
        key: 'addr:192.168.31.99:21118',
        ip: '192.168.31.99',
        hostname: 'unknown',
      );
      expect(genericUnknown.displayName, '192.168.31.99');
    });

    test('NeoDeviceCard.formatDisplayName strips .local suffix cleanly', () {
      expect(
        NeoDeviceCard.formatDisplayName('lwdemacbook-pro.local'),
        'lwdemacbook-pro',
      );
      expect(
        NeoDeviceCard.formatDisplayName('MacMini.LOCAL'),
        'MacMini',
      );
      expect(
        NeoDeviceCard.formatDisplayName('LAPTOP-27RKR2V1'),
        'LAPTOP-27RKR2V1',
      );
    });

    testWidgets('NeoSwitch toggles value and ignores taps when disabled',
        (tester) async {
      bool? latest;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                NeoSwitch(value: false, onChanged: (v) => latest = v),
                const NeoSwitch(value: true, onChanged: null),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.byType(NeoSwitch).first);
      await tester.pumpAndSettle();
      expect(latest, isTrue);

      latest = null;
      await tester.tap(find.byType(NeoSwitch).last);
      await tester.pumpAndSettle();
      expect(latest, isNull);
    });

    testWidgets('NeoSegmentedTabs switches active tab index on tap',
        (tester) async {
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: NeoSegmentedTabs(
                labels: const ['本机', '控制其他电脑'],
                selectedIndex: selected,
                onChanged: (idx) => setState(() => selected = idx),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('控制其他电脑'));
      await tester.pumpAndSettle();
      expect(selected, 1);
    });

    testWidgets('NeoDeviceCard renders phone silhouette and both actions',
        (tester) async {
      var primaryTapped = false;
      var secondaryTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 260,
              child: NeoDeviceCard(
                name: 'Pixel-9.local',
                statusLabel: '在线 12 ms',
                statusColor: NeoGlassColors.success,
                footerText: '192.168.31.205',
                artKind: NeoDeviceArtKind.phone,
                height: 100,
                artWidth: 46,
                compactActions: true,
                actionTooltip: '连接桌面',
                onActionTap: () => primaryTapped = true,
                secondaryActionIcon: Icons.folder_open_rounded,
                secondaryActionTooltip: '文件传输',
                onSecondaryActionTap: () => secondaryTapped = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Pixel-9'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.folder_open_rounded));
      await tester.pumpAndSettle();
      expect(secondaryTapped, isTrue);

      await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
      await tester.pumpAndSettle();
      expect(primaryTapped, isTrue);
    });
  });
}
