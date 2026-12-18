import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../l10n/localized_text.dart';

class LanguageScreen extends StatefulWidget {
  const LanguageScreen({super.key});
  @override
  State<LanguageScreen> createState() => _LanguageScreenState();
}

class _LanguageScreenState extends State<LanguageScreen> {
  late String _selected = AppLocaleController.instance.code;
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await AppLocaleController.instance.setLanguage(_selected);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: AppText('Could not change language. Please try again.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const FittedBox(
          fit: BoxFit.scaleDown,
          child: AppText('App language'),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const AppText(
                    'Done',
                    style: TextStyle(color: Color(0xFF008E86)),
                  ),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView.separated(
          itemCount: appLanguages.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final language = appLanguages[index];
            final selected = language.code == _selected;
            return ListTile(
              contentPadding: const EdgeInsetsDirectional.symmetric(
                horizontal: 24,
                vertical: 12,
              ),
              title: Text(language.name),
              selected: selected,
              selectedColor: AppColors.textDark,
              trailing: selected
                  ? const Icon(Icons.check, color: Color(0xFF008E86))
                  : null,
              onTap: _saving
                  ? null
                  : () => setState(() => _selected = language.code),
            );
          },
        ),
      ),
    );
  }
}
