import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/desktop_subpage_kit.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:koyze/features/ai/presentation/ai_schedules_screen.dart';
import 'package:koyze/features/ai/presentation/ai_settings_screen.dart';
import 'package:koyze/features/download/presentation/download_folder_screen.dart';
import 'package:koyze/features/equalizer/presentation/equalizer_screen.dart';
import 'package:koyze/features/lyric/presentation/lyric_display_screen.dart';
import 'package:koyze/features/nas/domain/nas_kind.dart';
import 'package:koyze/features/nas/presentation/nas_settings_screen.dart';
import 'package:koyze/features/settings/presentation/platform_api_screen.dart';
import 'package:koyze/features/settings/presentation/terms_screen.dart';
import 'package:koyze/features/subsonic/presentation/subsonic_settings_screen.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpDesktop(
    WidgetTester tester,
    Widget child, {
    bool isTv = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1280, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DesktopShellScope(
            isDesktopShell: true,
            isTv: isTv,
            floatingBottomObstruction: 96,
            child: child,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }

  final cases = <(String, Widget)>[
    ('EqualizerScreen', const EqualizerScreen()),
    ('LyricDisplayScreen', const LyricDisplayScreen()),
    ('DownloadFolderScreen', const DownloadFolderScreen()),
    ('PlatformApiScreen', const PlatformApiScreen(apis: [])),
    ('AiSchedulesScreen', const AiSchedulesScreen()),
    ('AiSettingsScreen', const AiSettingsScreen()),
    ('TermsScreen', const TermsScreen()),
    ('NasSettingsScreen(webdav)', const NasSettingsScreen(kind: NasKind.webdav)),
    ('SubsonicSettingsScreen', const SubsonicSettingsScreen()),
  ];

  for (final isTv in [false, true]) {
    for (final (name, widget) in cases) {
      testWidgets(
        '$name renders DesktopSubpageScaffold cleanly (${isTv ? "TV" : "Desktop"})',
        (tester) async {
          await pumpDesktop(tester, widget, isTv: isTv);
          expect(find.byType(DesktopSubpageScaffold), findsOneWidget);
          final headerRect = tester.getRect(find.byType(DesktopSubpageHeader));
          expect(headerRect.width, greaterThan(700));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
