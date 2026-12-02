import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoughtecho/gen_l10n/app_localizations.dart';
import 'package:thoughtecho/models/note_tag.dart';
import 'package:thoughtecho/models/quote_model.dart';
import 'package:thoughtecho/pages/home/growth_comparison_page.dart';
import 'package:thoughtecho/services/database_service.dart';
import 'package:thoughtecho/services/settings_service.dart';
import 'package:thoughtecho/widgets/media_player_widget.dart';

import '../home_page_test.dart' show MockDatabaseService;

void main() {
  testWidgets('keep recording stays visible from empty to first note',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final database = _ComparisonDatabase(initialRecordCount: 0);
    addTearDown(database.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<DatabaseService>.value(
        value: database,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: GrowthComparisonPage(
            tag: NoteTag(id: 'practice', name: 'Practice'),
            onAdd: () async => database.addFirstRecord(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final keepRecording = find.text('Keep recording');
    expect(keepRecording.hitTestable(), findsOneWidget);
    expect(find.text('First practice'), findsNothing);
    await tester.tap(keepRecording);
    await tester.pumpAndSettle();
    expect(find.text('First practice'), findsOneWidget);
    expect(keepRecording.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('original note is revoked when hidden on a narrow screen',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService(await SharedPreferences.getInstance());
    final database = _ComparisonDatabase();
    var editorOpenCount = 0;
    addTearDown(settings.dispose);
    addTearDown(database.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DatabaseService>.value(value: database),
          ChangeNotifierProvider<SettingsService>.value(value: settings),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: GrowthComparisonPage(
            tag: NoteTag(id: 'practice', name: 'Practice'),
            onAdd: () async => editorOpenCount++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Write a reflection'), findsNothing);

    final nextPage = MaterialLocalizations.of(
      tester.element(find.byType(GrowthComparisonPage)),
    ).nextPageTooltip;
    await tester.tap(find.byTooltip(nextPage).last);
    await tester.pumpAndSettle();
    expect(find.text('First practice'), findsNWidgets(2));

    database.restoreAnotherRecord();
    await tester.pumpAndSettle();
    expect(find.text('First practice'), findsNWidgets(2));

    await tester.tap(find.text('Open original note').first);
    await tester.pumpAndSettle();
    expect(find.text('First practice'), findsOneWidget);
    await tester.tap(find.text('Write a reflection'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'A private reflection');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('A private reflection'), findsOneWidget);
    expect(editorOpenCount, 0);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('First practice'), findsNWidgets(2));
    expect(find.text('A private reflection'), findsNothing);

    await tester.tap(find.text('Open original note').first);
    await tester.pumpAndSettle();
    expect(find.text('First practice'), findsOneWidget);

    expect(find.text('A private reflection'), findsOneWidget);
    database.hideFirst();
    await tester.pumpAndSettle();
    expect(find.text('First practice'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Latest practice'), findsOneWidget);
    expect(find.text('First practice'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('concurrent play requests pause the previous media before starting',
      () async {
    final group = MediaPlaybackGroup();
    final events = <String>[];
    final audio = Object();
    final video = Object();
    await Future.wait([
      group.play(
        audio,
        start: () async => events.add('audio plays'),
        pause: () async => events.add('audio pauses'),
      ),
      group.play(
        video,
        start: () async => events.add('video plays'),
        pause: () async => events.add('video pauses'),
      ),
    ]);
    await group.pause();
    expect(
        events, ['audio plays', 'audio pauses', 'video plays', 'video pauses']);
  });
}

class _ComparisonDatabase extends MockDatabaseService {
  _ComparisonDatabase({int initialRecordCount = 2})
      : _recordCount = initialRecordCount;

  int _recordCount;

  void addFirstRecord() {
    _recordCount = 1;
    notifyListeners();
  }

  final _first = Quote(
    id: 'earlier',
    content: 'First practice',
    date: '2026-01-01T00:00:00Z',
    tagIds: ['practice'],
  );
  final _latest = Quote(
    id: 'later',
    content: 'Latest practice',
    date: '2026-01-02T00:00:00Z',
    tagIds: ['practice'],
  );
  bool _hidden = false;

  bool _restored = false;

  void restoreAnotherRecord() {
    _restored = true;
    notifyListeners();
  }

  List<Quote> _visibleRecords(bool newestFirst) {
    final records = [
      if (!_hidden && _recordCount > 0) _first,
      if (_recordCount > 1) _latest,
      if (_restored)
        Quote(
          id: 'restored',
          content: 'Restored practice',
          date: '2026-01-03T00:00:00Z',
          tagIds: ['practice'],
        ),
    ];
    return newestFirst ? records.reversed.toList() : records;
  }

  @override
  Future<int?> getVisibleTagQuoteOffset({
    required String tagId,
    required String quoteId,
    required bool newestFirst,
  }) async {
    final index =
        _visibleRecords(newestFirst).indexWhere((q) => q.id == quoteId);
    return index < 0 ? null : index;
  }

  void hideFirst() {
    _hidden = true;
    notifyListeners();
  }

  @override
  Future<Quote?> getQuoteById(String id, {bool includeDeleted = false}) async {
    if (id != _first.id) return _latest;
    return _hidden
        ? _first.copyWith(tagIds: ['practice', DatabaseService.hiddenTagId])
        : _first;
  }

  @override
  Future<List<Quote>> getUserQuotes({
    List<String>? tagIds,
    String? categoryId,
    int offset = 0,
    int limit = 10,
    String orderBy = 'date DESC',
    String? searchQuery,
    List<String>? selectedWeathers,
    List<String>? selectedDayPeriods,
    bool excludeHiddenNotes = true,
    String? dateStart,
    String? dateEnd,
    bool includeDeleted = false,
  }) async {
    return _visibleRecords(!orderBy.startsWith('date ASC'))
        .skip(offset)
        .take(limit)
        .toList();
  }
}
