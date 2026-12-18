import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppLanguage {
  const AppLanguage(this.code, this.name, this.locale);
  final String code;
  final String name;
  final Locale locale;
}

const appLanguages = <AppLanguage>[
  AppLanguage('ar', 'العربية', Locale('ar')),
  AppLanguage('cs', 'Čeština', Locale('cs')),
  AppLanguage('de', 'Deutsch', Locale('de')),
  AppLanguage('el', 'Ελληνικά', Locale('el')),
  AppLanguage('en', 'English', Locale('en')),
  AppLanguage('es_419', 'Español (Latinoamérica)', Locale('es', '419')),
  AppLanguage('fi', 'Suomi', Locale('fi')),
  AppLanguage('fil', 'Filipino', Locale('fil')),
  AppLanguage('fr', 'Français', Locale('fr')),
  AppLanguage('he', 'עברית', Locale('he')),
  AppLanguage('hu', 'Magyar', Locale('hu')),
  AppLanguage('id', 'Bahasa Indonesia', Locale('id')),
  AppLanguage('it', 'Italiano', Locale('it')),
  AppLanguage('ja', '日本語', Locale('ja')),
  AppLanguage('km', 'ខ្មែរ', Locale('km')),
  AppLanguage('ko', '한국어', Locale('ko')),
  AppLanguage('ms_MY', 'Bahasa Melayu (Malaysia)', Locale('ms', 'MY')),
  AppLanguage('my_MM', 'မြန်မာ (မြန်မာ)', Locale('my', 'MM')),
  AppLanguage('nl', 'Nederlands', Locale('nl')),
  AppLanguage('pl', 'Polski', Locale('pl')),
  AppLanguage('pt_BR', 'Português (Brasil)', Locale('pt', 'BR')),
  AppLanguage('ro', 'Română', Locale('ro')),
  AppLanguage('ru', 'Русский', Locale('ru')),
  AppLanguage('sv', 'Svenska', Locale('sv')),
  AppLanguage('th', 'ภาษาไทย', Locale('th')),
  AppLanguage('tr', 'Türkçe', Locale('tr')),
  AppLanguage('uk', 'Українська', Locale('uk')),
  AppLanguage('ur', 'اردو', Locale('ur')),
  AppLanguage('vi', 'Tiếng Việt', Locale('vi')),
  AppLanguage(
    'zh_Hant',
    '繁體中文',
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  ),
];

/// Bundled translations: no network is used when changing language.
class AppLocaleController extends ChangeNotifier {
  AppLocaleController();
  static final instance = AppLocaleController();
  static const preferenceKey = 'app_language';
  String _code = 'en';
  Map<String, String> _messages = {};
  String get code => _code;
  AppLanguage get language =>
      appLanguages.firstWhere((item) => item.code == _code);
  Locale get locale => language.locale;

  Future<void> initialize() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getString(preferenceKey);
      final code = appLanguages.any((item) => item.code == saved)
          ? saved!
          : 'en';
      _messages = await _load(code);
      _code = code;
    } catch (error) {
      // A corrupted preference or language file must not block app startup.
      debugPrint('Unable to restore the app language: $error');
      _code = 'en';
      _messages = const {};
    }
  }

  Future<Map<String, String>> _load(String code) async {
    final json = await rootBundle.loadString(
      'assets/l10n/$code.json',
      cache: false,
    );
    return (jsonDecode(json) as Map<String, dynamic>).cast<String, String>();
  }

  Future<void> setLanguage(String code) async {
    if (code == _code) return;
    if (!appLanguages.any((item) => item.code == code)) {
      throw ArgumentError.value(code, 'code', 'Unsupported app language');
    }
    final messages = await _load(code);
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setString(preferenceKey, code)) {
      throw StateError('Could not save language');
    }
    _messages = messages;
    _code = code;
    notifyListeners();
  }

  String translate(String source, [List<Object?> arguments = const []]) {
    final template = _messages[source] ?? source;
    if (arguments.isEmpty) return template;
    return template.replaceAllMapped(RegExp(r'\{(\d+)\}'), (match) {
      final index = int.parse(match[1]!);
      return index < arguments.length ? '${arguments[index] ?? ''}' : match[0]!;
    });
  }
}

/// For messages produced outside a widget (export progress, native dialogs).
String tr(String source, [List<Object?> arguments = const []]) =>
    AppLocaleController.instance.translate(source, arguments);

class AppLocalizations {
  const AppLocalizations(this.locale);
  final Locale locale;
  static AppLocalizations of(BuildContext context) =>
      Localizations.of<AppLocalizations>(context, AppLocalizations) ??
      const AppLocalizations(Locale('en'));
  static const delegate = _AppLocalizationsDelegate();
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();
  @override
  bool isSupported(Locale locale) => appLanguages.any(
    (item) => item.locale.languageCode == locale.languageCode,
  );
  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture(AppLocalizations(locale));
  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

String mediaCount(int count, {required bool video}) =>
    tr(video ? 'Videos: {0}' : 'Photos: {0}', [count]);

String draftTimestamp(BuildContext context, DateTime date) {
  final material = MaterialLocalizations.of(context);
  final time = material.formatTimeOfDay(
    TimeOfDay.fromDateTime(date),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${material.formatCompactDate(date)} $time';
}
