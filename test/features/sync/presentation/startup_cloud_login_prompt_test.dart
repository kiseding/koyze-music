import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:koyze/core/widgets/koyze_menu.dart';
import 'package:koyze/features/cloud/domain/cloud_api_client.dart';
import 'package:koyze/features/cloud/presentation/cloud_provider.dart';
import 'package:koyze/features/sync/presentation/startup_cloud_login_prompt.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

final class _FakeCloudApiClient extends CloudApiClient {
  String? _baseUrl;
  bool _loggedIn = false;
  String? _username;
  String? _role;
  String? _token;
  final List<String> setBaseUrlCalls = [];
  final List<(String, String)> loginCalls = [];
  final List<(String, String)> registerCalls = [];
  Object? loginError;

  @override
  String? get baseUrl => _baseUrl;

  @override
  bool get isLoggedIn => _loggedIn;

  @override
  String? get username => _username;

  @override
  String? get role => _role;

  @override
  String? get token => _token;

  @override
  Future<void> load() async {}

  @override
  Future<void> setBaseUrl(String url) async {
    setBaseUrlCalls.add(url);
    _baseUrl = url;
  }

  @override
  Future<Map<String, dynamic>> login(String username, String password) async {
    loginCalls.add((username, password));
    if (loginError != null) throw loginError!;
    _loggedIn = true;
    _token = 'tok';
    _username = username;
    _role = 'user';
    return {'token': _token, 'username': username, 'role': 'user'};
  }

  @override
  Future<Map<String, dynamic>> register(
    String username,
    String password,
  ) async {
    registerCalls.add((username, password));
    _loggedIn = true;
    _token = 'tok';
    _username = username;
    _role = 'user';
    return {'token': _token, 'username': username, 'role': 'user'};
  }
}

Widget _buildRouterApp({
  required _FakeCloudApiClient api,
  required VoidCallback onReady,
}) {
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => const CupertinoPageScaffold(
          child: Center(child: Text('MAIN_HOME_SCREEN')),
        ),
      ),
    ],
  );
  return ProviderScope(
    overrides: [cloudApiProvider.overrideWithValue(api)],
    child: CupertinoApp.router(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: router,
      builder: (context, child) => StartupCloudLoginPrompt(
        onReady: onReady,
        child: child ?? const SizedBox.shrink(),
      ),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'startup login prompt switches protocol and logs in inside CupertinoApp.router builder on iOS',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        final api = _FakeCloudApiClient();
        var readyCalls = 0;

        await tester.pumpWidget(
          _buildRouterApp(api: api, onReady: () => readyCalls++),
        );
        await tester.pumpAndSettle();

        // Login screen should be visible on fresh launch.
        expect(find.text('MAIN_HOME_SCREEN'), findsNothing);
        expect(find.byType(KoyzePopupMenuButton<String>), findsOneWidget);

        // Tap protocol switcher and switch from https:// to http://.
        await tester.tap(find.byType(KoyzePopupMenuButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('http://').last);
        await tester.pumpAndSettle();
        expect(find.text('http://'), findsOneWidget);

        // Tap and enter text into all three fields (server, username, password).
        final fields = find.byType(CupertinoTextField);
        expect(fields, findsNWidgets(3));

        await tester.tap(fields.at(0));
        await tester.pump();
        await tester.enterText(fields.at(0), '192.168.1.10:8787');
        await tester.pump();

        await tester.tap(fields.at(1));
        await tester.pump();
        await tester.enterText(fields.at(1), 'alice');
        await tester.pump();

        await tester.tap(fields.at(2));
        await tester.pump();
        await tester.enterText(fields.at(2), 'secret123');
        await tester.pump();

        // Tap "登录并开始同步".
        await tester.tap(find.text('登录并开始同步'));
        await tester.pumpAndSettle();

        expect(api.setBaseUrlCalls, ['http://192.168.1.10:8787']);
        expect(api.loginCalls, [('alice', 'secret123')]);
        expect(readyCalls, 1);
        expect(find.text('MAIN_HOME_SCREEN'), findsOneWidget);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(startupCloudLoginPromptSeenKey), isTrue);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('startup login prompt allows tapping fields and HTTPS login on iOS', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final api = _FakeCloudApiClient();
      var readyCalls = 0;

      await tester.pumpWidget(
        _buildRouterApp(api: api, onReady: () => readyCalls++),
      );
      await tester.pumpAndSettle();

      final fields = find.byType(CupertinoTextField);
      expect(fields, findsNWidgets(3));

      await tester.tap(fields.at(0));
      await tester.pump();
      await tester.enterText(fields.at(0), 'sync.example.com');
      await tester.pump();

      await tester.tap(fields.at(1));
      await tester.pump();
      await tester.enterText(fields.at(1), 'bob');
      await tester.pump();

      await tester.tap(fields.at(2));
      await tester.pump();
      await tester.enterText(fields.at(2), 'pass456');
      await tester.pump();

      await tester.tap(find.text('登录并开始同步'));
      await tester.pumpAndSettle();

      expect(api.setBaseUrlCalls, ['https://sync.example.com']);
      expect(api.loginCalls, [('bob', 'pass456')]);
      expect(readyCalls, 1);
      expect(find.text('MAIN_HOME_SCREEN'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'switching protocol after typing host updates submitted URL on iOS',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        final api = _FakeCloudApiClient();
        var readyCalls = 0;

        await tester.pumpWidget(
          _buildRouterApp(api: api, onReady: () => readyCalls++),
        );
        await tester.pumpAndSettle();

        final fields = find.byType(CupertinoTextField);
        await tester.tap(fields.at(0));
        await tester.pump();
        await tester.enterText(fields.at(0), '192.168.1.20:8787');
        await tester.pump();

        // Switch from https:// to http:// while the server field already has focus.
        await tester.tap(find.byType(KoyzePopupMenuButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('http://').last);
        await tester.pumpAndSettle();

        await tester.tap(fields.at(1));
        await tester.pump();
        await tester.enterText(fields.at(1), 'carol');
        await tester.pump();

        await tester.tap(fields.at(2));
        await tester.pump();
        await tester.enterText(fields.at(2), 'pw789');
        await tester.pump();

        await tester.tap(find.text('登录并开始同步'));
        await tester.pumpAndSettle();

        expect(find.text('请填写服务器、用户名和密码'), findsNothing);
        expect(api.setBaseUrlCalls, ['http://192.168.1.20:8787']);
        expect(api.loginCalls, [('carol', 'pw789')]);
        expect(readyCalls, 1);
        expect(find.text('MAIN_HOME_SCREEN'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('startup login prompt allows skipping into main app', (
    tester,
  ) async {
    final api = _FakeCloudApiClient();
    var readyCalls = 0;

    await tester.pumpWidget(
      _buildRouterApp(api: api, onReady: () => readyCalls++),
    );
    await tester.pumpAndSettle();

    expect(find.text('MAIN_HOME_SCREEN'), findsNothing);
    await tester.tap(find.text('跳过这一步'));
    await tester.pumpAndSettle();

    expect(readyCalls, 1);
    expect(find.text('MAIN_HOME_SCREEN'), findsOneWidget);
  });
}
