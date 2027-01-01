import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/fx_icon_button.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:koyze/features/custom_source/domain/source_script_validation.dart';
import 'package:koyze/features/custom_source/domain/custom_source.dart';
import 'package:koyze/features/custom_source/domain/custom_source_service.dart';
import 'package:koyze/features/custom_source/presentation/custom_source_provider.dart';
import 'package:koyze/features/custom_source/presentation/custom_source_screen.dart';

void main() {
  final importButton = find.byWidgetPredicate(
    (widget) =>
        widget is FxIconButton && widget.tooltip == 'Import from a link',
  );

  for (final tv in [false, true]) {
    testWidgets(
      '${tv ? "TV" : "Desktop"} lays out source pairs and adapts to narrow widths',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1050, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final sources = [
          for (var i = 0; i < 3; i++)
            _linkedSource().copyWith(
              id: 'src-$i',
              name: 'Source $i',
              description: i == 1 ? 'First line\nSecond line' : '',
            ),
        ];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              customSourceServiceProvider.overrideWithValue(
                _NoopService(listed: sources),
              ),
            ],
            child: CupertinoApp(
              home: DesktopShellScope(
                isDesktopShell: true,
                isTv: tv,
                child: const CustomSourceScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Rect card(int i) => tester.getRect(find.byKey(ValueKey('src-$i')));
        expect(card(1).top, card(0).top);
        expect(card(1).left, greaterThan(card(0).right));
        expect(card(2).top, greaterThanOrEqualTo(card(1).bottom));
        expect(card(2).left, card(0).left);
        expect(card(2).width, card(0).width);
        await tester.binding.setSurfaceSize(const Size(660, 900));
        await tester.pumpAndSettle();
        expect(card(1).left, card(0).left);
        expect(card(1).top, greaterThanOrEqualTo(card(0).bottom));
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'paste classification uses the LX header and leaves JSON structured',
    () {
      expect(
        isValidSourceScript(
          '/* @name obfuscated */\n(function(a){return a})(1);',
        ),
        isTrue,
      );
      expect(isValidSourceScript('{"id":"source","script":"..."}'), isFalse);
    },
  );
  testWidgets(
    'URL import completion after dismissal does not touch dead dialog',
    (tester) async {
      final completion = Completer<bool>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            customSourceServiceProvider.overrideWithValue(_NoopService()),
            importCustomSourceFromUrlProvider.overrideWithValue(
              (_) => completion.future,
            ),
          ],
          child: const CupertinoApp(home: CustomSourceScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(importButton);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(CupertinoTextField),
        'https://example.com/a.js',
      );
      await tester.tap(find.text('Import'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      completion.complete(true);
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Imported'), findsNothing);
    },
  );

  testWidgets('URL import closes safely with a focused input', (tester) async {
    final completion = Completer<bool>();
    String? submitted;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          customSourceServiceProvider.overrideWithValue(_NoopService()),
          importCustomSourceFromUrlProvider.overrideWithValue((url) {
            submitted = url;
            return completion.future;
          }),
        ],
        child: const CupertinoApp(home: CustomSourceScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(importButton);
    await tester.pumpAndSettle();
    const url = 'https://example.com/a.js';
    await tester.enterText(find.byType(CupertinoTextField), url);
    await tester.tap(find.text('Import'));
    await tester.pump();
    expect(submitted, url);

    completion.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoTextField), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('link-imported source offers Update, others do not', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          customSourceServiceProvider.overrideWithValue(_NoopService()),
        ],
        child: const CupertinoApp(home: CustomSourceScreen()),
      ),
    );
    await tester.pumpAndSettle();
    // 文件/手动导入的源没有原链接，不该出现「更新」。
    expect(find.text('Update'), findsNothing);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          customSourceServiceProvider.overrideWithValue(
            _NoopService(listed: [_linkedSource()]),
          ),
        ],
        child: const CupertinoApp(home: CustomSourceScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Update'), findsOneWidget);
  });

  testWidgets('Update re-downloads the script from the stored link', (
    tester,
  ) async {
    final updated = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          customSourceServiceProvider.overrideWithValue(
            _NoopService(listed: [_linkedSource()], onUpdate: updated.add),
          ),
        ],
        child: const CupertinoApp(home: CustomSourceScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    expect(updated, ['linked']);
    expect(tester.takeException(), isNull);
  });
}

class _NoopService extends CustomSourceService {
  _NoopService({this.listed, this.onUpdate});

  final List<CustomSource>? listed;
  final void Function(String id)? onUpdate;

  @override
  List<CustomSource> get sources =>
      listed ??
      [
        CustomSource(
          id: 'source',
          name: 'Source',
          description: '',
          version: '1',
          author: 'Tester',
          script: '',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      ];

  @override
  Future<void> init() async {}

  @override
  Future<bool> updateSourceFromUrl(String id) async {
    onUpdate?.call(id);
    return true;
  }
}

CustomSource _linkedSource() => CustomSource(
  id: 'linked',
  name: 'Linked',
  description: '',
  version: '1',
  author: 'Tester',
  script: '/* @name Linked */\n// v2',
  sourceUrl: 'https://example.com/a.js',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);
