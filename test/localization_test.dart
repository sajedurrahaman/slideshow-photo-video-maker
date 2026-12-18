import 'dart:convert';
import 'dart:io';

import 'package:clip_craft_slideshow/app/l10n/localized_text.dart';
import 'package:clip_craft_slideshow/app/screens/language_screen.dart';
import 'package:clip_craft_slideshow/app/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget localizedApp(Widget home) => ListenableBuilder(
  listenable: AppLocaleController.instance,
  builder: (_, _) => MaterialApp(
    locale: AppLocaleController.instance.locale,
    supportedLocales: appLanguages.map((language) => language.locale),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: home,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    // Read bundled translations synchronously under the widget-test clock.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      final key = utf8.decode(Uint8List.sublistView(message!));
      if (key.startsWith('assets/l10n/')) {
        return ByteData.sublistView(File(key).readAsBytesSync());
      }
      return messenger.delegate.send('flutter/assets', message);
    });
    SharedPreferences.setMockInitialValues({});
    await AppLocaleController.instance.initialize();
  });

  test('All 30 catalogs are complete and retain their placeholders', () {
    expect(appLanguages, hasLength(30));
    final source =
        jsonDecode(File('assets/l10n/en.json').readAsStringSync()) as Map;
    final placeholder = RegExp(r'\{\d+\}');
    for (final language in appLanguages) {
      final messages = jsonDecode(
        File('assets/l10n/${language.code}.json').readAsStringSync(),
      ) as Map;
      expect(messages.keys.toSet(), source.keys.toSet(), reason: language.code);
      expect(
        GlobalMaterialLocalizations.delegate.isSupported(language.locale),
        isTrue,
      );
      for (final key in source.keys.cast<String>()) {
        final value = messages[key] as String;
        expect(value.trim(), isNotEmpty, reason: '${language.code}: $key');
        expect(value, isNot(contains('ZX')), reason: '${language.code}: $key');
        expect(
          placeholder.allMatches(value).map((m) => m[0]).toList()..sort(),
          placeholder.allMatches(key).map((m) => m[0]).toList()..sort(),
          reason: '${language.code}: $key',
        );
      }
    }
  });

  test('Selection persists across controller recreation and invalid codes are rejected', () async {
    final controller = AppLocaleController();
    await controller.initialize();
    expect(controller.code, 'en');
    await controller.setLanguage('fr');
    final reloaded = AppLocaleController();
    await reloaded.initialize();
    expect(reloaded.code, 'fr');
    expect(reloaded.translate('Settings'), isNot('Settings'));
    await expectLater(reloaded.setLanguage('invalid'), throwsArgumentError);
    expect(reloaded.code, 'fr');
  });

  test('Unsupported saved locale falls back to English', () async {
    SharedPreferences.setMockInitialValues({
      AppLocaleController.preferenceKey: 'unknown',
    });
    final controller = AppLocaleController();
    await controller.initialize();
    expect(controller.code, 'en');
  });

  testWidgets(
    'Existing text rebuilds in Arabic while user text stays unchanged',
    (tester) async {
      await tester.pumpWidget(
        localizedApp(
          const Scaffold(
            body: Column(children: [AppText('Settings'), Text('Music')]),
          ),
        ),
      );
      expect(find.text('Settings'), findsOneWidget);
      await AppLocaleController.instance.setLanguage('ar');
      await tester.pumpAndSettle();
      expect(find.text(tr('Settings')), findsOneWidget);
      expect(find.text('Settings'), findsNothing);
      expect(find.text('Music'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.byType(AppText))),
        TextDirection.rtl,
      );
      expect(tr('Photos: {0}', [12]), contains('12'));
    },
  );

  testWidgets(
    'Language selection applies only after Done and updates Settings',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(localizedApp(const SettingsScreen()));
      await tester.tap(find.text('Language'));
      await tester.pumpAndSettle();
      expect(find.byType(LanguageScreen), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Français'),
        250,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Français'));
      expect(AppLocaleController.instance.code, 'en');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(AppLocaleController.instance.code, 'fr');
      expect(find.text(tr('Settings')), findsOneWidget);
      expect(find.text('Français'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Back cancels an unconfirmed language choice', (tester) async {
    await tester.pumpWidget(localizedApp(const SettingsScreen()));
    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('العربية'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(AppLocaleController.instance.code, 'en');
  });

  testWidgets('Settings supports every locale on a narrow screen', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(localizedApp(const SettingsScreen()));
    for (final language in appLanguages) {
      await AppLocaleController.instance.setLanguage(language.code);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: language.code);
      expect(find.text(tr('Settings')), findsOneWidget, reason: language.code);
      final context = tester.element(find.byType(SettingsScreen));
      expect(
        Directionality.of(context),
        ['ar', 'he', 'ur'].contains(language.code)
            ? TextDirection.rtl
            : TextDirection.ltr,
        reason: language.code,
      );
      expect(
        draftTimestamp(context, DateTime(2026, 12, 18, 11, 30)),
        isNotEmpty,
      );
      expect(find.text(language.name), findsOneWidget, reason: language.code);
    }
  });
}
