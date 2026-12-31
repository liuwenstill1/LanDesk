import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hbb/common/neo_glass_theme.dart';
import 'package:flutter_hbb/common/widgets/neo_connect_steps.dart';
import 'package:flutter_hbb/desktop/lan/lan_desktop_host_panel.dart';
import 'package:flutter_hbb/mobile/lan/lan_host.dart';
import 'package:flutter_hbb/mobile/touch/lan_session_toolbar.dart';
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

    testWidgets('NeoDeviceCard shows a full address with custom port uncut',
        (tester) async {
      const target = '192.168.31.247:21119';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 163,
              child: NeoDeviceCard(
                name: 'MacBook Pro',
                statusLabel: '在线 4 ms',
                statusColor: NeoGlassColors.success,
                footerText: target,
                artKind: NeoDeviceArtKind.laptop,
                onActionTap: () {},
              ),
            ),
          ),
        ),
      );

      final paragraph = tester.renderObject<RenderParagraph>(find.text(target));
      expect(paragraph.didExceedMaxLines, isFalse);
    });

    test('LanHostNetworkHelper.sanitizeDeviceDisplayName cleans and truncates',
        () {
      expect(LanHostNetworkHelper.sanitizeDeviceDisplayName('   '), '');
      expect(
        LanHostNetworkHelper.sanitizeDeviceDisplayName('  书房 Win11\n\t '),
        '书房 Win11',
      );
      expect(
        LanHostNetworkHelper.sanitizeDeviceDisplayName('Mac\x00Book\x1F'),
        'MacBook',
      );
      final long = 'x' * 64;
      expect(
        LanHostNetworkHelper.sanitizeDeviceDisplayName(long).length,
        LanHostNetworkHelper.maxDeviceDisplayNameLength,
      );
    });

    test('mergeDiscoveredHost reflects renamed controlled host and alias clear',
        () {
      const initial = LanHost(
        key: 'id:1001',
        ip: '192.168.31.17',
        rustdeskId: '1001',
        hostname: 'LAPTOP-27RKR2V1',
        platform: 'Windows',
      );
      const renamedDiscovery = LanHost(
        key: 'id:1001',
        ip: '192.168.31.17',
        rustdeskId: '1001',
        hostname: '书房主机',
        platform: 'Windows',
        discoveredOnline: true,
      );

      final merged = mergeDiscoveredHost([initial], renamedDiscovery);
      expect(merged.single.displayName, '书房主机');

      final withLocalAlias = merged.single.copyWith(alias: '本地备注');
      expect(withLocalAlias.displayName, '本地备注');
      expect(withLocalAlias.copyWith(alias: '').displayName, '书房主机');
    });

    testWidgets('NeoDeviceCard triggers hover rename and secondary right-click',
        (tester) async {
      var renameTapped = false;
      var rightClicked = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: NeoDeviceCard(
                  name: '书房主机',
                  statusLabel: '在线 1 ms',
                  statusColor: NeoGlassColors.success,
                  footerText: '192.168.31.17',
                  artKind: NeoDeviceArtKind.monitor,
                  height: 100,
                  artWidth: 46,
                  compactActions: true,
                  onTap: () {},
                  onRenameTap: () => renameTapped = true,
                  onSecondaryTapDown: (_) => rightClicked = true,
                ),
              ),
            ),
          ),
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(NeoDeviceCard)));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      expect(renameTapped, isTrue);

      await tester.tap(
        find.byType(NeoDeviceCard),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(rightClicked, isTrue);
    });

    test('formatSessionDelayLabel appends ms and normalizes zero-fps delay',
        () {
      expect(formatSessionDelayLabel(null, null), '');
      expect(formatSessionDelayLabel('  ', '60'), '');
      expect(formatSessionDelayLabel('14', '60'), '14 ms');
      expect(formatSessionDelayLabel('14ms', '60'), '14ms');
      expect(formatSessionDelayLabel('99', '0'), '0 ms');
      expect(formatSessionDelayLabel('99', '0 0'), '0 ms');
    });
    testWidgets('NeoConnectSteps marks finished steps and spins the current one',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
          home: Scaffold(
              body: NeoConnectSteps(current: 2, target: '192.168.31.10'))));
      expect(find.text('打开远程画面'), findsOneWidget);
      expect(find.text('192.168.31.10'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsNWidgets(2));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });
  });
}
