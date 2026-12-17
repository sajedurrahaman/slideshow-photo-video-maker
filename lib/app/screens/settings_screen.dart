import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/constants/app_constants.dart';
import '../core/responsive/app_responsive.dart';
import '../services/rate_app_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _lightMode = true;
  String _language = 'English (US)';

  Future<void> _openUrl(String url) async {
    final uri = Uri.parse(url);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Could not open link')));
    }
  }

  Future<void> _chooseLanguage() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(18),
              child: Text(
                'Language',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            for (final language in const ['English (US)', 'বাংলা'])
              ListTile(
                title: Text(language),
                trailing: _language == language
                    ? const Icon(Icons.check, color: Color(0xFF3488F5))
                    : null,
                onTap: () => Navigator.pop(context, language),
              ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
    if (selected != null) setState(() => _language = selected);
  }

  @override
  Widget build(BuildContext context) {
    final rs = AppResponsive.of(context);
    final dark = !_lightMode;
    final background = dark ? const Color(0xFF171923) : const Color(0xFFF2F4FC);
    final cardColor = dark ? const Color(0xFF252936) : Colors.white;
    final titleColor = dark ? Colors.white : const Color(0xFF383A3D);
    final iconSize = rs.w(40).clamp(36.0, 44.0);

    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: Icon(
            Icons.arrow_back,
            color: dark ? Colors.white : Colors.black,
          ),
          onPressed: () => Navigator.maybePop(context),
        ),
        title: Text(
          'Settings',
          style: TextStyle(
            color: titleColor,
            fontSize: rs.sp(18),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      body: ResponsiveBody(
        child: ListView(
          padding: EdgeInsets.fromLTRB(rs.w(24), rs.h(24), rs.w(24), rs.h(28)),
          children: [
            _card(
              cardColor,
              child: _row(
                icon: _SettingsIcon(
                  size: iconSize,
                  colors: const [Color(0xFF29A7FF), Color(0xFF4D55FF)],
                  icon: Icons.translate_rounded,
                ),
                title: 'Language',
                titleColor: titleColor,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _language,
                      style: TextStyle(
                        color: titleColor,
                        fontSize: rs.sp(15),
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    SizedBox(width: rs.w(10)),
                    Icon(Icons.chevron_right, color: titleColor, size: 26),
                  ],
                ),
                onTap: _chooseLanguage,
              ),
            ),
            SizedBox(height: rs.h(14)),
            _card(
              cardColor,
              child: _row(
                icon: _SettingsIcon(
                  size: iconSize,
                  colors: const [Color(0xFFFF9B42), Color(0xFFFF4D48)],
                  icon: Icons.wb_sunny_rounded,
                ),
                title: 'Light Mode',
                titleColor: titleColor,
                trailing: Switch.adaptive(
                  value: _lightMode,
                  activeTrackColor: const Color(0xFFD7D7D7),
                  inactiveTrackColor: const Color(0xFF4D5361),
                  activeThumbColor: Colors.white,
                  inactiveThumbColor: const Color(0xFFB6BAC3),
                  onChanged: (value) => setState(() => _lightMode = value),
                ),
                onTap: () => setState(() => _lightMode = !_lightMode),
              ),
            ),
            SizedBox(height: rs.h(14)),
            _card(
              cardColor,
              child: Column(
                children: [
                  _row(
                    icon: _SettingsIcon(
                      size: iconSize,
                      colors: const [Color(0xFFFF9E35), Color(0xFFFF3158)],
                      icon: Icons.person_add_alt_1_rounded,
                    ),
                    title: 'Share with Friend',
                    titleColor: titleColor,
                    onTap: () {
                      SharePlus.instance.share(
                        ShareParams(
                          text:
                              'Check out ${AppConstants.appName} — make photo slideshows easily!',
                        ),
                      );
                    },
                  ),
                  _row(
                    icon: _SettingsIcon(
                      size: iconSize,
                      colors: const [Color(0xFFFFD928), Color(0xFFFF8A00)],
                      icon: Icons.star_rounded,
                    ),
                    title: 'Rate Us',
                    titleColor: titleColor,
                    onTap: () => RateAppService.rateUs(),
                  ),
                  _row(
                    icon: _SettingsIcon(
                      size: iconSize,
                      colors: const [Color(0xFF31B7FF), Color(0xFF6D62FF)],
                      icon: Icons.dashboard_customize_rounded,
                    ),
                    title: 'More App',
                    titleColor: titleColor,
                    onTap: () => RateAppService.openStore(),
                  ),
                ],
              ),
            ),
            SizedBox(height: rs.h(14)),
            _card(
              cardColor,
              child: Column(
                children: [
                  _row(
                    icon: _SettingsIcon(
                      size: iconSize,
                      colors: const [Color(0xFF00B98A), Color(0xFF00D58A)],
                      icon: Icons.verified_user_rounded,
                    ),
                    title: 'Privacy Policy',
                    titleColor: titleColor,
                    onTap: () => _openUrl(
                      'https://sites.google.com/view/graphicscycle/home',
                    ),
                  ),
                  _row(
                    icon: _SettingsIcon(
                      size: iconSize,
                      colors: const [Color(0xFFFF5B74), Color(0xFFFFA900)],
                      icon: Icons.assignment_rounded,
                    ),
                    title: 'Terms & Conditions',
                    titleColor: titleColor,
                    onTap: () => _openUrl(
                      'https://sites.google.com/view/graphicscycle/home',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(Color color, {required Widget child}) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(12),
    ),
    child: child,
  );

  Widget _row({
    required Widget icon,
    required String title,
    required Color titleColor,
    required VoidCallback onTap,
    Widget? trailing,
  }) {
    final rs = AppResponsive.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: rs.h(82),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: rs.w(22)),
          child: Row(
            children: [
              icon,
              SizedBox(width: rs.w(18)),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: titleColor,
                    fontSize: rs.sp(16),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              trailing ??
                  Icon(Icons.chevron_right, color: titleColor, size: 26),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsIcon extends StatelessWidget {
  const _SettingsIcon({
    required this.size,
    required this.colors,
    required this.icon,
  });

  final double size;
  final List<Color> colors;
  final IconData icon;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        borderRadius: BorderRadius.circular(size * .28),
      ),
      child: Icon(icon, size: size * .58, color: Colors.white),
    ),
  );
}
