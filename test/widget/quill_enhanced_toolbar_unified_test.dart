import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thoughtecho/gen_l10n/app_localizations.dart';
import 'package:thoughtecho/widgets/quill_enhanced_toolbar_unified.dart';
import 'package:thoughtecho/widgets/unified_media_import_dialog.dart';

void main() {
  testWidgets('mobile can retry microphone permission and cancel recording',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const permissions =
        MethodChannel('flutter.baseflow.com/permissions/methods');
    const recorder = MethodChannel('tingecho/note_audio');
    var grantPermission = false;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(permissions, (call) async {
      expect(call.method, 'requestPermissions');
      return <int, int>{7: grantPermission ? 1 : 0};
    });
    messenger.setMockMethodCallHandler(recorder, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(permissions, null);
      messenger.setMockMethodCallHandler(recorder, null);
    });

    final imported = <String>[];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: UnifiedMediaImportDialog(
          mediaType: 'audio',
          onMediaImported: imported.add,
        ),
      ),
    ));

    final record = find.text('Record directly');
    await tester.tap(record);
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(record.hitTestable(), findsOneWidget);

    grantPermission = true;
    await tester.tap(record);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(calls, ['start']);
    expect(find.text('Recording...', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Cancel').hitTestable());
    await tester.pumpAndSettle();
    expect(calls, ['start', 'cancel']);
    expect(imported, isEmpty);
    expect(record.hitTestable(), findsOneWidget);
  },
      variant: const TargetPlatformVariant(
          {TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('record button is visible without scrolling on a narrow editor',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 660));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = QuillController.basic();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [
        ...AppLocalizations.localizationsDelegates,
        FlutterQuillLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: UnifiedQuillToolbar(controller: controller)),
    ));

    final mic = find.byTooltip('Record Audio');
    expect(mic.hitTestable(), findsOneWidget);
    await tester.tap(mic);
    await tester.pumpAndSettle();
    expect(find.text('Record directly').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  },
      variant: const TargetPlatformVariant(
          {TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('media import dialog cannot be dismissed through the barrier', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = QuillController.basic();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          ...AppLocalizations.localizationsDelegates,
          FlutterQuillLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: UnifiedQuillToolbar(controller: controller),
        ),
      ),
    );

    final insertImageButton = find.byTooltip('Insert Image');
    await tester.ensureVisible(insertImageButton);
    await tester.tap(insertImageButton);
    await tester.pumpAndSettle();
    expect(find.byType(UnifiedMediaImportDialog), findsOneWidget);

    await tester.tapAt(const Offset(1, 1));
    await tester.pumpAndSettle();

    expect(find.byType(UnifiedMediaImportDialog), findsOneWidget);
  });

  testWidgets(
    'UnifiedQuillToolbar is wrapped with an independent RepaintBoundary',
    (tester) async {
      final controller = QuillController.basic();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            ...AppLocalizations.localizationsDelegates,
            FlutterQuillLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: UnifiedQuillToolbar(controller: controller),
          ),
        ),
      );

      final toolbarBoundaryFinder = find.descendant(
        of: find.byType(UnifiedQuillToolbar),
        matching: find.byType(RepaintBoundary),
      );
      expect(toolbarBoundaryFinder, findsOneWidget);

      final renderBoundary =
          tester.renderObject<RenderRepaintBoundary>(toolbarBoundaryFinder);
      expect(renderBoundary.isRepaintBoundary, isTrue);
    },
  );

  testWidgets(
    'editing text and cursor blink do not mark toolbar RenderRepaintBoundary dirty',
    (tester) async {
      final controller = QuillController.basic();
      addTearDown(controller.dispose);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            ...AppLocalizations.localizationsDelegates,
            FlutterQuillLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                UnifiedQuillToolbar(controller: controller),
                Expanded(
                  child: RepaintBoundary(
                    child: QuillEditor(
                      controller: controller,
                      scrollController: scrollController,
                      focusNode: focusNode,
                      config: const QuillEditorConfig(
                        autoFocus: true,
                        showCursor: true,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final toolbarBoundaryFinder = find.descendant(
        of: find.byType(UnifiedQuillToolbar),
        matching: find.byType(RepaintBoundary),
      );
      final toolbarRenderObject =
          tester.renderObject<RenderRepaintBoundary>(toolbarBoundaryFinder);

      expect(toolbarRenderObject.isRepaintBoundary, isTrue);
      expect(toolbarRenderObject.debugNeedsPaint, isFalse);

      // Trigger text modification in the editor
      controller.document.insert(0, 'Hello TingEcho');
      expect(toolbarRenderObject.debugNeedsPaint, isFalse);

      await tester.pump();
      expect(toolbarRenderObject.debugNeedsPaint, isFalse);

      // Trigger selection / cursor movement
      controller.updateSelection(
        const TextSelection.collapsed(offset: 5),
        ChangeSource.local,
      );
      expect(toolbarRenderObject.debugNeedsPaint, isFalse);

      await tester.pump();
      expect(toolbarRenderObject.debugNeedsPaint, isFalse);

      // Trigger cursor blinking animation cycles
      await tester.pump(const Duration(milliseconds: 500));
      expect(toolbarRenderObject.debugNeedsPaint, isFalse);

      await tester.pump(const Duration(milliseconds: 500));
      expect(toolbarRenderObject.debugNeedsPaint, isFalse);
    },
  );
}
