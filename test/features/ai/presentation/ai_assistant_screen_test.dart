import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koyze/features/ai/domain/ai_chat.dart';
import 'package:koyze/features/ai/domain/ai_config.dart';
import 'package:koyze/features/ai/presentation/ai_assistant_screen.dart';
import 'package:koyze/features/ai/presentation/ai_provider.dart';
import 'package:koyze/features/ai/presentation/ai_schedules_screen.dart';
import 'package:koyze/l10n/app_strings.dart';

import '../../../test_helpers/icon_finder.dart';
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('窄屏下标题和状态贴着返回键，从右侧中间按钮打开定时任务', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const CupertinoPageScaffold(child: SizedBox.shrink()),
        ),
        GoRoute(
          path: '/ai-assistant',
          builder: (_, _) => const AiAssistantScreen(),
        ),
        GoRoute(
          path: '/ai-schedules',
          builder: (_, _) => const AiSchedulesScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: _container(),
        child: CupertinoApp.router(
          locale: const Locale('en'),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final chat = router.push<void>('/ai-assistant');
    await tester.pumpAndSettle();

    final back = tester.getRect(find.byType(CupertinoNavigationBarBackButton));
    final title = tester.getRect(find.text('AI assistant'));
    final status = tester.getRect(
      find.descendant(
        of: find.byType(CupertinoNavigationBar),
        matching: find.text('Configure the AI endpoint first'),
      ),
    );
    expect(title.left - back.right, inInclusiveRange(0, 8));
    expect(status.left, closeTo(title.left + 10, 1)); // 状态圆点与间距
    expect(status.top, greaterThanOrEqualTo(title.bottom));
    final add = tester.getCenter(findKoyzeIcon(CupertinoIcons.chat_bubble_text));
    final tasks = findKoyzeIcon(CupertinoIcons.clock_fill);
    final settings = tester.getCenter(findKoyzeIcon(CupertinoIcons.slider_horizontal_3));
    expect(tester.getCenter(tasks).dx, closeTo((add.dx + settings.dx) / 2, 1));
    await tester.tap(tasks);
    await tester.pumpAndSettle();
    expect(find.byType(AiSchedulesScreen), findsOneWidget);
    await tester.tap(find.byType(CupertinoNavigationBarBackButton));
    await tester.pumpAndSettle();
    expect(find.text('AI assistant'), findsOneWidget);
    await tester.tap(find.byType(CupertinoNavigationBarBackButton));
    await tester.pumpAndSettle();
    await chat;
  });

  testWidgets('定时任务的回复也走气泡，并标出来源', (tester) async {
    final container = _container();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const CupertinoApp(
          locale: Locale('en'),
          home: AiAssistantScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    container
        .read(aiChatProvider.notifier)
        .recordScheduled(
          title: 'Morning picks',
          text: 'Picked 5 songs for you',
        );
    await tester.pumpAndSettle();

    expect(find.text('Picked 5 songs for you'), findsOneWidget);
    expect(find.text('Scheduled · Morning picks'), findsOneWidget);

    // 助手消息靠左，是气泡（最近的那层 Align 就是它的对齐方式）。
    final align = tester.widget<Align>(
      find
          .ancestor(
            of: find.text('Picked 5 songs for you'),
            matching: find.byType(Align),
          )
          .first,
    );
    expect(align.alignment, Alignment.centerLeft);
  });

  testWidgets('失败气泡带上接口原话，而不是只有一句泛泛的提示', (tester) async {
    await tester.pumpWidget(
      _app([aiChatProvider.overrideWith(_FailedChat.new)]),
    );
    await tester.pumpAndSettle();

    expect(find.text('The endpoint rejected this request'), findsOneWidget);
    expect(find.textContaining('maximum context length'), findsOneWidget);
  });

  testWidgets('横屏紧凑尺寸下空态抬头与双列示例卡、悬浮输入胶囊一屏无溢出', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(642, 402);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(CupertinoTextField), findsOneWidget);
    // 悬浮输入框底部留白与侧栏协调，高度紧凑不挤占示例区。
    final composerRect = tester.getRect(find.byType(CupertinoTextField));
    expect(composerRect.bottom, lessThan(402));
    expect(composerRect.height, lessThan(56));
  });

  testWidgets('宽横屏空态采用左介绍卡与右双列示例网格分栏布局', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(960, 440);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final ctx = tester.element(find.byType(AiAssistantScreen));
    final s = S.of(ctx);
    final titleRect = tester.getRect(find.text(s.aiAssistantEmptyTitle));
    final exampleRect = tester.getRect(find.text(s.aiAssistantExample1));
    // 左侧介绍卡片在左半区，右侧示例卡位于其右方。
    expect(titleRect.right, lessThan(exampleRect.left));
  });
}

ProviderContainer _container([List<Override> extra = const []]) {
  final container = ProviderContainer(overrides: extra);
  addTearDown(container.dispose);
  return container;
}

Widget _app([List<Override> extra = const []]) => UncontrolledProviderScope(
  container: _container(extra),
  child: const CupertinoApp(locale: Locale('en'), home: AiAssistantScreen()),
);

/// 固定返回一条失败回复，用来验气泡的文案。
class _FailedChat extends AiChatNotifier {
  @override
  AiChatState build() => const AiChatState(
    entries: [
      AiChatEntry(
        role: AiChatRole.assistant,
        failure: AiFailureKind.rejected,
        detail: 'maximum context length is 8192 tokens',
      ),
    ],
  );
}
