import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../gen_l10n/app_localizations.dart';
import '../../models/note_tag.dart';
import '../../models/quote_model.dart';
import '../../services/database_service.dart';
import '../../utils/app_logger.dart';
import '../../utils/aptabase_helper.dart';
import '../../widgets/app_loading_view.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/media_player_widget.dart';
import '../../widgets/quote_content_widget.dart';

typedef _ComparisonSide = ({
  Quote quote,
  String? previousId,
  String? nextId,
  String? selectedId,
});

class GrowthComparisonPage extends StatefulWidget {
  const GrowthComparisonPage({
    super.key,
    required this.tag,
    required this.onAdd,
  });

  final NoteTag tag;
  final Future<void> Function() onAdd;

  @override
  State<GrowthComparisonPage> createState() => _GrowthComparisonPageState();
}

class _GrowthComparisonPageState extends State<GrowthComparisonPage>
    with WidgetsBindingObserver {
  late final DatabaseService _database;
  late Future<({_ComparisonSide? earliest, _ComparisonSide? latest})> _records;
  String? _earlierId;
  String? _laterId;
  int _loadGeneration = 0;
  bool _openingOriginal = false;
  bool _openingEditor = false;
  final _playback = MediaPlaybackGroup();

  @override
  void initState() {
    super.initState();
    _database = context.read<DatabaseService>();
    _records = _load();
    _database.addListener(_refresh);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _database.removeListener(_refresh);
    unawaited(_pausePlayback());
    super.dispose();
  }

  Future<_ComparisonSide?> _loadSide({
    required bool newestFirst,
    required String? selectedId,
  }) async {
    final rank = selectedId == null
        ? 0
        : await _database.getVisibleTagQuoteOffset(
            tagId: widget.tag.id,
            quoteId: selectedId,
            newestFirst: newestFirst,
          );
    final offset = rank ?? 0;
    final orderBy = newestFirst ? 'date DESC, id DESC' : 'date ASC, id ASC';
    final hasPrevious = offset > 0;
    final rows = await _database.getUserQuotes(
      tagIds: [widget.tag.id],
      orderBy: orderBy,
      offset: hasPrevious ? offset - 1 : 0,
      limit: hasPrevious ? 3 : 2,
    );
    final index = hasPrevious ? 1 : 0;
    // A write can move or remove the selected note between these two queries.
    // Never show a different note as though it were still the selected one.
    if (selectedId != null &&
        rank != null &&
        (rows.length <= index || rows[index].id != selectedId)) {
      return _loadSide(newestFirst: newestFirst, selectedId: null);
    }
    if (rows.isEmpty) return null;
    return (
      quote: rows[index],
      previousId: hasPrevious ? rows.first.id : null,
      nextId: rows.length > index + 1 ? rows[index + 1].id : null,
      selectedId: rank == null ? null : selectedId,
    );
  }

  Future<({_ComparisonSide? earliest, _ComparisonSide? latest})> _load() async {
    final generation = ++_loadGeneration;
    final results = await Future.wait([
      _loadSide(newestFirst: false, selectedId: _earlierId),
      _loadSide(newestFirst: true, selectedId: _laterId),
    ]);
    if (mounted && generation == _loadGeneration) {
      _earlierId = results.first?.selectedId;
      _laterId = results.last?.selectedId;
    }
    return (earliest: results.first, latest: results.last);
  }

  Future<void> _pausePlayback() async {
    try {
      await _playback.pause();
    } catch (error, stack) {
      logError('暂停对照页媒体失败', error: error, stackTrace: stack);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(_pausePlayback());
  }

  void _refresh() {
    unawaited(_pausePlayback());
    final records = _load();
    setState(() {
      _records = records;
    });
  }

  Future<void> _openEditor() async {
    if (_openingEditor) return;
    _openingEditor = true;
    try {
      await _pausePlayback();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;

      await widget.onAdd();
      if (mounted) _refresh();
    } finally {
      _openingEditor = false;
    }
  }

  Future<void> _openOriginal(String id) async {
    if (_openingOriginal) return;
    _openingOriginal = true;
    try {
      await _pausePlayback();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      AptabaseHelper.trackPageView('growth_original_note');
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (context) {
            final l10n = AppLocalizations.of(context);
            return Scaffold(
              appBar: AppBar(title: Text(l10n.growthOpenOriginal)),
              body: SafeArea(
                child: ListenableBuilder(
                  listenable: _database,
                  builder: (context, _) => FutureBuilder<Quote?>(
                    future: _database.getQuoteById(id),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const AppLoadingView();
                      }
                      final note = snapshot.data;
                      if (note == null ||
                          note.isDeleted ||
                          note.tagIds.contains(DatabaseService.hiddenTagId)) {
                        return Center(child: Text(l10n.noteNotFound));
                      }
                      return MediaPlaybackScope(
                        playback: _playback,
                        child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            QuoteContent(
                              key: ValueKey(note.id),
                              quote: note,
                              showFullContent: true,
                            ),
                            const Divider(),
                            _OriginalNoteReflection(noteId: id),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            );
          },
        ),
      );
    } finally {
      await _pausePlayback();
      _openingOriginal = false;
    }
  }

  Widget _recordCard(
    BuildContext context,
    _ComparisonSide side,
    ValueChanged<String> onSelectionChanged,
  ) {
    final quote = side.quote;
    final previousId = side.previousId;
    final nextId = side.nextId;
    final date = MaterialLocalizations.of(context)
        .formatFullDate(quote.parsedDate.toLocal());
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip:
                      MaterialLocalizations.of(context).previousPageTooltip,
                  onPressed: previousId == null
                      ? null
                      : () => onSelectionChanged(previousId),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(child: Text(date, textAlign: TextAlign.center)),
                IconButton(
                  tooltip: MaterialLocalizations.of(context).nextPageTooltip,
                  onPressed:
                      nextId == null ? null : () => onSelectionChanged(nextId),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            if (quote.id case final id? when id.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: () => _openOriginal(id),
                  child: Text(AppLocalizations.of(context).growthOpenOriginal),
                ),
              ),
            QuoteContent(
              key: ValueKey(quote.id),
              quote: quote,
              showFullContent: true,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.growthComparisonForTag(widget.tag.name)),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          heightFactor: 1,
          child: FilledButton.tonalIcon(
            onPressed: _openEditor,
            icon: const Icon(Icons.add),
            label: Text(l10n.growthContinueRecording),
          ),
        ),
      ),
      body: MediaPlaybackScope(
        playback: _playback,
        child: SafeArea(
          top: false,
          child: FutureBuilder(
            future: _records,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const AppLoadingView();
              }
              if (snapshot.hasError) {
                return Center(
                  child:
                      TextButton(onPressed: _refresh, child: Text(l10n.retry)),
                );
              }
              final records = snapshot.requireData;
              final earlierSide = records.earliest;
              final laterSide = records.latest;
              if (earlierSide == null || laterSide == null) {
                return Center(child: Text(l10n.noNotesFound));
              }

              final earlier = _recordCard(context, earlierSide, (id) {
                _earlierId = id;
                _refresh();
              });
              final oneRecord = earlierSide.quote.id == laterSide.quote.id &&
                  earlierSide.previousId == null &&
                  earlierSide.nextId == null &&
                  laterSide.previousId == null &&
                  laterSide.nextId == null;
              if (oneRecord) {
                return ListView(
                  padding: const EdgeInsets.all(12),
                  children: [earlier],
                );
              }
              final later = _recordCard(context, laterSide, (id) {
                _laterId = id;
                _refresh();
              });
              return LayoutBuilder(
                builder: (context, constraints) => ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    if (constraints.maxWidth >= 760)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: earlier),
                          Expanded(child: later)
                        ],
                      )
                    else ...[earlier, later],
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _OriginalNoteReflection extends StatefulWidget {
  const _OriginalNoteReflection({required this.noteId});

  final String noteId;

  @override
  State<_OriginalNoteReflection> createState() =>
      _OriginalNoteReflectionState();
}

class _OriginalNoteReflectionState extends State<_OriginalNoteReflection> {
  final _preferences = SharedPreferences.getInstance();
  bool _editing = false;

  String get _storageKey => 'tingecho.note_reflection.${widget.noteId}';

  Future<void> _edit(SharedPreferences preferences, String initialText) async {
    if (_editing) return;
    _editing = true;
    final l10n = AppLocalizations.of(context);
    var draft = initialText;
    try {
      final text = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.growthWriteReflection),
          scrollable: true,
          content: TextFormField(
            initialValue: initialText,
            autofocus: true,
            keyboardType: TextInputType.multiline,
            minLines: 3,
            maxLines: 5,
            maxLength: 1000,
            decoration: InputDecoration(hintText: l10n.writeYourThoughts),
            onChanged: (value) => draft = value,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(draft.trim()),
              child: Text(l10n.save),
            ),
          ],
        ),
      );
      if (!mounted || text == null || text == initialText) return;
      final saved = text.isEmpty
          ? await preferences.remove(_storageKey)
          : await preferences.setString(_storageKey, text);
      if (!saved) throw StateError('Could not save note reflection');
      if (!mounted) return;
      setState(() {});
      AptabaseHelper.trackEvent('feature_used', {
        'action': 'growth_save_reflection',
      });
    } catch (error, stack) {
      logError('保存笔记感想失败', error: error, stackTrace: stack);
      if (mounted) AppSnackBar.error(context, l10n.operationFailedSimple);
    } finally {
      _editing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return FutureBuilder<SharedPreferences>(
      future: _preferences,
      builder: (context, snapshot) {
        if (snapshot.hasError) return Text(l10n.operationFailedSimple);
        final preferences = snapshot.data;
        if (preferences == null) return const SizedBox.shrink();
        final reflection = preferences.getString(_storageKey) ?? '';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (reflection.isNotEmpty) ...[
              Text(l10n.growthReflection,
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Text(reflection),
            ],
            TextButton(
              onPressed: () => _edit(preferences, reflection),
              child: Text(
                reflection.isEmpty ? l10n.growthWriteReflection : l10n.edit,
              ),
            ),
          ],
        );
      },
    );
  }
}
