import 'dart:io';

import 'package:clip_craft_slideshow/app/l10n/app_localizations.dart';
import 'package:clip_craft_slideshow/app/screens/home_screen.dart';
import 'package:clip_craft_slideshow/app/screens/splash_screen.dart';
import 'package:clip_craft_slideshow/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppLocaleController.preferenceKey: 'fr',
    });
    await AppLocaleController.instance.initialize();
  });

  testWidgets('App opens the splash and Home in the saved language', (
    tester,
  ) async {
    final docs = Directory.systemTemp.createTempSync('clipcraft-home-');
    addTearDown(() => docs.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => docs.path,
    );
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    await tester.runAsync(
      () => Future.wait([
        precacheImage(const AssetImage('assets/images/slideshow.png'), context),
        precacheImage(const AssetImage('assets/images/studio.png'), context),
      ]),
    );
    await tester.pumpWidget(const ClipCraftApp());
    await tester.pump();
    expect(find.byType(SplashScreen), findsOneWidget);
    expect(
      find.text(tr('Turn Your Photos into Amazing Videos')),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 1700));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text('Diaporama'), findsOneWidget);
    expect(find.text(tr('Quick Tools')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
