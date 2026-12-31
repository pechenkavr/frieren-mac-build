import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frieren_vpn/app/l10n/app_strings.dart';
import 'package:frieren_vpn/app/providers.dart';
import 'package:frieren_vpn/app/theme/frieren_theme.dart';
import 'package:frieren_vpn/core_bridge/stub_backend.dart';
import 'package:frieren_vpn/data/db/app_database.dart';
import 'package:frieren_vpn/features/home/home_screen.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  testWidgets('HomeScreen switches TUN -> Sing-box -> Proxy -> Sing-box -> Xray TUN', (tester) async {
    late Directory tmpDir;
    late AppDatabase db;
    await tester.runAsync(() async {
      tmpDir = await Directory.systemTemp.createTemp('frieren_mode_test_');
      db = AppDatabase(p.join(tmpDir.path, 'test.db'));
      await db.getSettings();
    });
    final backend = StubVpnBackend();

    await tester.binding.setSurfaceSize(const Size(1160, 760));
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        backendProvider.overrideWithValue(backend),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await tester.binding.setSurfaceSize(null);
      await tester.runAsync(() async {
        await db.close();
        await tmpDir.delete(recursive: true);
      });
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: FrierenTheme.dark(),
          home: FrierenLocaleScope(
            lang: 'ru',
            child: Scaffold(
              body: HomeScreen(
                onOpenSubscriptions: () {},
                onOpenRouting: () {},
              ),
            ),
          ),
        ),
      ),
    );

    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    Future<void> clickAt(Offset pos) async {
      await mouse.moveTo(pos);
      await tester.pump(const Duration(milliseconds: 30));
      await mouse.down(pos);
      await tester.pump(const Duration(milliseconds: 30));
      await mouse.up();
      await tester.pump();
    }

    // 1. Open TUN menu by clicking TUN quick bar
    await clickAt(tester.getCenter(find.text('TUN').last));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Sing-box'), findsOneWidget);

    // 2. Click Sing-box
    await clickAt(tester.getCenter(find.text('Sing-box')));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 180)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect((await tester.runAsync(() => db.getSettings()))!.tunnelMode, 'sing_box');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Sing-box'), findsWidgets);

    // 3. Click Proxy
    await clickAt(tester.getCenter(find.text('Proxy')));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 180)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect((await tester.runAsync(() => db.getSettings()))!.tunnelMode, 'system_proxy');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 4. Click Sing-box slot -> restores sing_box
    await clickAt(tester.getCenter(find.text('Sing-box').last));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 180)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect((await tester.runAsync(() => db.getSettings()))!.tunnelMode, 'sing_box');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 5. Open menu again and click Xray TUN
    await clickAt(tester.getCenter(find.text('Sing-box').last));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Xray TUN'), findsOneWidget);
    await clickAt(tester.getCenter(find.text('Xray TUN')));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 180)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect((await tester.runAsync(() => db.getSettings()))!.tunnelMode, 'xray_tun');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Xray TUN'), findsWidgets);
  });
}
