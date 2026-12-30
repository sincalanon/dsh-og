// About DSH Go: the version, updates, open-source licenses and the project's
// one home: github.com/sincalanon/dsh-og.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../state/app_info.dart';
import '../../state/update_state.dart';
import '../shell/brand_mark.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../update/update_tiles.dart';
import 'settings_widgets.dart';

/// The project page the About page points to.
const dshOgRepoHost = 'github.com/sincalanon/dsh-og';
const dshOgRepoUrl = 'https://github.com/sincalanon/dsh-og';

/// The installed version as the app shows it: `0.9.6 (10271234)`.
String installedVersionLabel(WidgetRef ref) {
  // What Android reports as installed (the compiled-in constant until it does).
  final installed = ref.watch(appUpdateProvider.select((s) => s.current));
  return installed.build == null ? installed.name : '${installed.name} (${installed.build})';
}

class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final version = installedVersionLabel(ref);
    return AppPage.list(
      title: l10n.hubAbout,
      children: [
        SettingsSection(
          children: [
            SettingsTile(
              spot: Spots.version,
              value: Text(version, style: AppType.tabular(theme.textTheme.bodyMedium!)),
            ),
            const AppUpdateTiles(),
            Semantics(
              link: true,
              child: SettingsTile(
                key: const ValueKey('about-project-github'),
                icon: AppIcons.openExternal,
                title: l10n.hubAboutGithub,
                subtitle: dshOgRepoHost,
                trailing: Icon(AppIcons.openExternal, size: 18, color: colors.textTertiary),
                onTap: () => unawaited(_openRepo(context)),
              ),
            ),
            SettingsTile(
              spot: Spots.licenses,
              onTap: () => showLicensePage(
                context: context,
                applicationName: AppInfo.name,
                applicationVersion: version,
                applicationIcon: const Padding(padding: EdgeInsets.all(12), child: BrandMark(size: 56, tile: true)),
                applicationLegalese: AppInfo.disclaimer,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _openRepo(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final copied = context.l10n.commonCopied;
    try {
      if (await launchUrl(Uri.parse(dshOgRepoUrl), mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    // No browser: put the address on the clipboard instead.
    await Clipboard.setData(const ClipboardData(text: dshOgRepoUrl));
    messenger?.showSnackBar(SnackBar(content: Text(copied)));
  }
}
