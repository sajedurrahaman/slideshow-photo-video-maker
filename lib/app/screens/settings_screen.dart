import 'dart:developer' show log;
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/constants/app_constants.dart';
import '../core/responsive/app_responsive.dart';
import '../services/rate_app_service.dart';
import '../l10n/localized_text.dart';
import 'language_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final bool _lightMode = true;

  void _showComingSoon() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: AppText('Coming soon')));
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.parse(url);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: AppText('Could not open link')));
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocalizations.of(context);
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
        title: AppText(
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
          padding: EdgeInsets.fromLTRB(rs.w(24), rs.h(16), rs.w(24), rs.h(16)),
          children: [
            _card(
              cardColor,
              child: _row(
                icon: _SettingsIcon(
                  size: iconSize,
                  asset: 'assets/images/settings/language.png',
                ),
                title: 'Language',
                titleColor: titleColor,
                trailing: Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.max,
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          AppLocaleController.instance.language.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: titleColor,
                            fontSize: rs.sp(12),
                          ),
                        ),
                      ),
                      Icon(Icons.chevron_right, color: titleColor, size: 26),
                    ],
                  ),
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const LanguageScreen(),
                  ),
                ),
              ),
            ),
            SizedBox(height: rs.h(14)),
            _card(
              cardColor,
              child: _row(
                icon: _SettingsIcon(
                  size: iconSize,
                  asset: 'assets/images/settings/light_mode.png',
                ),
                title: 'Light Mode',
                titleColor: titleColor,
                trailing: Switch.adaptive(
                  value: _lightMode,
                  activeTrackColor: const Color(0xFFD7D7D7),
                  inactiveTrackColor: const Color(0xFF4D5361),
                  activeThumbColor: Colors.white,
                  inactiveThumbColor: const Color(0xFFB6BAC3),
                  onChanged: (_) => _showComingSoon(),
                ),
                onTap: _showComingSoon,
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
                      asset: 'assets/images/settings/share_with_friend.png',
                    ),
                    title: 'Share with Friend',
                    titleColor: titleColor,
                    onTap: () {
                      SharePlus.instance.share(
                        ShareParams(
                          uri: Uri.parse(
                            'https://play.google.com/store/apps/details?id=${AppConstants.packageId}',
                          ),
                        ),
                      );
                    },
                  ),
                  _row(
                    icon: _SettingsIcon(
                      size: iconSize,
                      asset: 'assets/images/settings/rate_us.png',
                    ),
                    title: 'Rate Us',
                    titleColor: titleColor,
                    onTap: () => RateAppService.rateUs(),
                  ),
                  _row(
                    icon: _SettingsIcon(
                      size: iconSize,
                      asset: 'assets/images/settings/more_app.png',
                    ),
                    title: 'More App',
                    titleColor: titleColor,
                    onTap: () async {
                      try {
                        if (Platform.isAndroid) {
                          final url = Uri.parse(
                            'https://play.google.com/store/apps/dev?id=6584495725981374366',
                          );
                          await launchUrl(
                            url,
                            mode: LaunchMode.externalApplication,
                          );
                        } else if (Platform.isIOS) {
                          final url = Uri.parse(
                            'https://apps.apple.com/us/developer/md-sajedur-rahaman/id1586019019',
                          );
                          await launchUrl(
                            url,
                            mode: LaunchMode.externalApplication,
                          );
                        }
                      } catch (e) {
                        log(e.toString());
                      }
                    },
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
                      asset: 'assets/images/settings/privacy_policy.png',
                    ),
                    title: 'Privacy Policy',
                    titleColor: titleColor,
                    onTap: () => _openUrl(
                      'https://sites.google.com/view/slideshow-photovideomaker',
                    ),
                  ),
                  _row(
                    icon: _SettingsIcon(
                      size: iconSize,
                      asset: 'assets/images/settings/terms_conditions.png',
                    ),
                    title: 'Terms & Conditions',
                    titleColor: titleColor,
                    onTap: () => _openUrl(
                      'https://sites.google.com/view/photoslideshowvideomaker',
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
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: rs.h(72)),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: rs.w(22)),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              icon,
              SizedBox(width: rs.w(14)),
              Flexible(
                fit: FlexFit.tight,
                child: AppText(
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
  const _SettingsIcon({required this.size, required this.asset});

  final double size;
  final String asset;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Image.asset(asset, fit: BoxFit.contain, excludeFromSemantics: true),
  );
}
