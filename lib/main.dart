import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app/l10n/app_localizations.dart';

import 'package:provider/provider.dart';

import 'app/ads/admob_bootstrap.dart';
import 'app/core/responsive/app_responsive.dart';
import 'app/core/theme/app_theme.dart';
import 'app/router/app_router.dart';
import 'app/services/firebase_bootstrap.dart';
import 'app/services/slideshow_project.dart';
import 'app/utils/force_update_upgrader.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLocaleController.instance.initialize();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Noto Color Emoji',
      'Unicode Emoji',
    ], await rootBundle.loadString('hosting_public/emojis/NOTICE.txt'));
  });
  await FirebaseBootstrap.init();
  await initializeMobileAds();
  runApp(const ClipCraftApp());
}

class ClipCraftApp extends StatelessWidget {
  const ClipCraftApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => SlideshowProject(),
      child: ListenableBuilder(
        listenable: AppLocaleController.instance,
        builder: (context, _) => MaterialApp.router(
          locale: AppLocaleController.instance.locale,
          supportedLocales: appLanguages.map((language) => language.locale),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          title: 'Slideshows',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          routerConfig: appRouter,
          builder: (context, child) {
            return ResponsiveApp(
              child: wrapWithForceUpdateAlert(
                child: child ?? const SizedBox.shrink(),
              ),
            );
          },
        ),
      ),
    );
  }
}
