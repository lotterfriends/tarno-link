import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../icons.dart';
import '../item_images.dart';
import '../list_transfer/read_lists.dart';
import '../list_transfer/transfer.dart';
import '../models.dart';
import '../photo.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/move_items.dart';
import '../widgets/save_pdf.dart';
import 'list_screen.dart';

String _entries(int n) => n == 1 ? '1 Eintrag' : '$n Einträge';

/// Nach „mit“.
String _withEntries(int n) => n == 1 ? '1 Eintrag' : '$n Einträgen';

/// Speichert [list] oder, ohne sie, ausgewählte Listen als JSON-Datei.
class ExportDialog extends StatefulWidget {
  const ExportDialog({super.key, this.list});

  final PlannerList? list;

  @override
  State<ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<ExportDialog> {
  late final Set<String> _ids = {
    if (widget.list case final list?)
      list.id
    else
      for (final l in context.read<AppState>().data.lists) l.id,
  };
  bool _images = true;
  bool _busy = false;
  String? _error;

  Future<void> _export() async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final data = state.data;
    final lists = data.lists.where((l) => _ids.contains(l.id)).toList();
    var missing = 0;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final json = await exportLists(data, [for (final l in lists) l.id],
          now: wallNow(),
          loadImages: !_images
              ? null
              : (item) async {
                  final jpegs = <String>[];
                  for (final image in data.imagesOf(item)) {
                    final jpeg = await state.loadImage(image);
                    jpeg == null ? missing++ : jpegs.add(base64Encode(jpeg));
                  }
                  // Von manchen fehlen noch Teile.
                  missing += {
                        for (final p in data.imagePartsOf(item)) p.imageId,
                      }.length -
                      data.imagesOf(item).length;
                  return jpegs;
                });
      final saved = await saveFile(
          [lists.length == 1 ? lists.first.name : 'Listen', formatDay(today())],
          utf8.encode(json),
          ending: 'json',
          mimeType: 'application/json');
      if (!mounted) return;
      if (!saved) {
        // Speichern abgebrochen.
        setState(() => _busy = false);
        return;
      }
      Navigator.pop(context);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(missing == 0
                ? 'Datei gespeichert'
                : 'Datei gespeichert. $missing '
                    '${missing == 1 ? 'Bild fehlt' : 'Bilder fehlen'} darin, '
                    'weil dieses Gerät sie noch nicht geladen hat.')));
    } catch (e) {
      debugPrint('Listen nicht exportiert: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Die Datei konnte nicht gespeichert werden.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final theme = Theme.of(context);
    final lists = data.lists;
    final chosen = lists.where((l) => _ids.contains(l.id)).toList();
    final hasImages = data.imageParts.any((p) => _ids.contains(p.listId));
    return AlertDialog(
      title: Text(widget.list == null ? 'Listen exportieren' : 'Exportieren'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.list == null)
            for (final l in lists)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                secondary: ListIcon(l.icon),
                title: Text(l.name),
                subtitle: switch (data.person(l.personId)?.name ??
                    data.category(l.categoryId)?.name) {
                  null => null,
                  final group => Text(group),
                },
                value: _ids.contains(l.id),
                onChanged: (on) => setState(
                    () => on! ? _ids.add(l.id) : _ids.remove(l.id)),
              )
          else
            Text('„${widget.list!.name}“ mit '
                '${_withEntries(data.itemsOf(widget.list!.id).length)} als '
                'JSON-Datei. Sie lässt sich hier wieder importieren.'),
          if (hasImages)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mit Bildern'),
              value: _images,
              onChanged: (v) => setState(() => _images = v),
            ),
          const SizedBox(height: 16),
          Text('Die Datei ist nicht verschlüsselt. Wer sie hat, kann sie '
              'lesen.', style: theme.textTheme.bodySmall),
          if (_error case final error?) ...[
            const SizedBox(height: 16),
            Text(error, style: TextStyle(color: theme.colorScheme.error)),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Abbrechen')),
        FilledButton(
            onPressed: _busy || chosen.isEmpty ? null : _export,
            child: Text(_busy ? 'Moment …' : 'Speichern')),
      ],
    );
  }
}

/// Liest Listen aus einer Datei oder eingefügtem Text, zeigt sie und legt sie
/// an, oder ihre Einträge in der Liste [into].
class ImportEditor extends StatefulWidget {
  const ImportEditor({super.key, this.into});

  final String? into;

  @override
  State<ImportEditor> createState() => _ImportEditorState();
}

class _ImportEditorState extends State<ImportEditor> {
  final _text = TextEditingController();
  final _name = TextEditingController();
  String? _file;
  String? _error;
  bool _reading = false;

  ImportSource? _source;
  final _chosen = <TransferList>{};
  bool _withDone = true;

  late String? _into = widget.into;
  Audience _audience = Audience.family;

  /// Kategorien wie in der Datei, sonst alle Listen in [_category].
  bool _fileCategories = false;
  String? _category;

  /// Von Hand Gewähltes bleibt, wenn sich der eingefügte Text ändert.
  bool _audienceChosen = false;
  bool _nameChosen = false;
  bool _categoryChosen = false;
  final _unticked = <String>{};

  /// Alle Einträge in der Vorschau, nicht nur die ersten.
  bool _all = false;

  /// Woran der Import gerade arbeitet; `null` = er läuft nicht.
  ({String text, double? value})? _progress;

  /// Gesetzt, sobald alles angelegt ist. Dann steht hier nur noch das.
  ImportResult? _result;
  int _brokenImages = 0;
  int _leftOut = 0;
  bool _undoing = false;

  @override
  void dispose() {
    _text.dispose();
    _name.dispose();
    super.dispose();
  }

  void _read(ImportSource Function() read) {
    ImportSource? source;
    String? error;
    try {
      source = read();
    } on ImportException catch (e) {
      error = e.message;
    } catch (e) {
      debugPrint('Import nicht lesbar: $e');
      error = 'Die Datei ließ sich nicht lesen.';
    }
    final state = context.read<AppState>();
    setState(() {
      _source = source;
      _error = error;
      _all = false;
      _chosen
        ..clear()
        ..addAll([
          for (final l in source?.lists ?? const <TransferList>[])
            if (!_unticked.contains(l.name)) l,
        ]);
      if (source == null) return;
      if (!_nameChosen) _name.text = source.lists.first.name;
      if (!_categoryChosen) {
        _fileCategories =
            source.lists.any((l) => l.category?.isNotEmpty ?? false);
      }
      // Persönliches soll nicht aus Versehen für alle sichtbar werden.
      final narrowest = source.lists
          .map((l) => l.audience ?? Audience.family)
          .reduce((a, b) => a.index > b.index ? a : b);
      final fromFile = Audience.values
              .skip(narrowest.index)
              .where(state.canUse)
              .firstOrNull ??
          Audience.family;
      if (!_audienceChosen || fromFile.index > _audience.index) {
        _audience = fromFile;
      }
    });
  }

  Future<void> _pick() async {
    if (_reading) return;
    try {
      // Nach Endung zu filtern blendet auf Android passende Dateien aus.
      final file = await FilePicker.pickFile();
      if (file == null || !mounted) return;
      setState(() => _reading = true);
      // Große Dateien halten danach kurz alles an.
      await WidgetsBinding.instance.endOfFrame;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      _text.clear();
      _file = file.name;
      _nameChosen = _categoryChosen = false;
      _unticked.clear();
      _read(() => readListsFile(file.name, bytes));
    } catch (e) {
      debugPrint('Datei nicht lesbar: $e');
      if (mounted) {
        setState(() => _error = 'Die Datei ließ sich nicht lesen.');
      }
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  void _typed(String text) {
    _file = null;
    if (text.trim().isEmpty) {
      setState(() {
        _source = null;
        _error = null;
        _chosen.clear();
      });
    } else {
      _read(() => readListsText(text));
    }
  }

  /// Bilder der Datei, wenn nötig verkleinert.
  Future<List<NewItemImage>> _imagesOf(TransferItem item) async {
    final jpegs = <String>[];
    for (final image in item.images) {
      final Uint8List bytes;
      try {
        bytes = base64Decode(image);
      } on FormatException {
        _brokenImages++;
        continue;
      }
      final ready = bytes.length > 3 &&
          bytes[0] == 0xff &&
          bytes[1] == 0xd8 &&
          bytes.length <= itemPhoto.maxBytes;
      final jpeg = ready ? image : await preparePhoto(bytes, itemPhoto);
      jpeg == null ? _brokenImages++ : jpegs.add(jpeg);
    }
    return NewItemImage.all(jpegs);
  }

  /// Die gewählten Listen in der Reihenfolge der Datei.
  List<TransferList> get _lists =>
      [...?_source?.lists.where(_chosen.contains)];

  /// Wie viele Einträge so in der App ankommen.
  int get _count => _lists.fold(
      0, (n, l) => n + l.items.length - (_withDone ? 0 : l.done));

  /// Was „Importieren“ jetzt täte, damit es nicht erst danach klar wird.
  String? _plan(AppData data) {
    final lists = _lists;
    if (lists.isEmpty) return null;
    final n = _count;
    if (data.list(_into) case final into?) {
      final place = placeOf(data, into);
      return n == 0
          ? 'Es gibt nichts zu importieren, alles ist schon erledigt.'
          : '${_entries(n)} ${n == 1 ? 'kommt' : 'kommen'} in '
              '„${into.name}“${place.isEmpty ? '' : ' ($place)'}.';
    }
    if (_source!.lists.length > 1) {
      return '${lists.length == 1 ? '1 neue Liste' : '${lists.length} neue Listen'} '
          'mit ${_withEntries(n)}.';
    }
    final name = _name.text.trim();
    final category = _fileCategories
        ? lists.single.category
        : data.category(_category)?.name;
    return 'Neue Liste „${name.isEmpty ? 'Importierte Liste' : name}“'
        '${category?.isNotEmpty ?? false ? ' ($category)' : ''} mit '
        '${_withEntries(n)}.';
  }

  /// Zeigt den Fortschritt, bevor es weitergeht.
  Future<void> _show(String text, [double? value]) async {
    if (!mounted) return;
    setState(() => _progress = (text: text, value: value));
    await WidgetsBinding.instance.endOfFrame;
  }

  Future<void> _pickTarget() async {
    final several = (_source?.lists.length ?? 0) > 1;
    final choice = await showDialog<({String? id})>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('Wohin?'),
        children: [
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: const Icon(Icons.add),
            title: Text(several ? 'Neue Listen' : 'Neue Liste'),
            selected: _into == null,
            onTap: () => Navigator.pop(dialog, (id: null)),
          ),
          ...targetLists(dialog.watch<AppState>().data,
              selected: _into,
              onTap: (l) => Navigator.pop(dialog, (id: l.id))),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    setState(() {
      _into = choice.id;
      _error = null;
    });
  }

  Future<bool> _import() async {
    try {
      return await _run();
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  Future<bool> _run() async {
    final source = _source;
    if (source == null || _chosen.isEmpty) {
      setState(() => _error ??= source == null
          ? 'Bitte eine Datei wählen oder Text einfügen'
          : 'Bitte mindestens eine Liste wählen');
      return false;
    }
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    bool listGone() {
      if (mounted) setState(() => _into = null);
      messenger.showSnackBar(const SnackBar(
          content: Text('Die Liste gibt es nicht mehr. Bitte wähle neu, '
              'wohin die Einträge sollen.')));
      return false;
    }

    if (_into != null && state.data.list(_into) == null) return listGone();
    if (_into == null && !state.canUse(_audience)) {
      // Das Konto ist inzwischen ein Kinderkonto.
      setState(() => _audience = Audience.personal);
      messenger.showSnackBar(const SnackBar(
          content: Text('Listen nur für Eltern kann dein Konto nicht mehr '
              'anlegen. Bitte wähle neu, wer die Liste sieht.')));
      return false;
    }
    if (_into != null && _count == 0) {
      setState(() => _error = 'Alle Einträge sind schon erledigt. Bitte '
          'schalte „Erledigte mitnehmen“ ein.');
      return false;
    }
    // Was jetzt gewählt ist, gilt, auch wenn die Bilder lange dauern.
    FocusManager.instance.primaryFocus?.unfocus();
    final route = ModalRoute.of(context);
    final (into, audience, withDone) = (_into, _audience, _withDone);
    final (fileCategories, category) = (_fileCategories, _category);
    final lists = _lists;
    _leftOut = lists.fold(0, (n, l) => n + l.items.length) - _count;
    if (source.lists.length == 1 && _into == null) {
      lists.single.name = _name.text.trim();
    }
    _brokenImages = 0;
    final withImages = [
      for (final l in lists)
        for (final i in l.items)
          if (i.images.isNotEmpty)
            if (imageOwner(l, i, withDone: withDone) case final owner?)
              (i, owner),
    ];
    final images = <TransferItem, List<NewItemImage>>{};
    for (final (n, (item, owner)) in withImages.indexed) {
      await _show('Bilder werden vorbereitet, ${n + 1} von '
          '${withImages.length} …', n / withImages.length);
      images[owner] = await _imagesOf(item);
    }
    await _show('Einträge werden angelegt …');
    late ImportResult result;
    await state.update(images: {
      for (final i in images.values.expand((i) => i)) ...i.contents,
    }, (d) {
      result = addLists(d, lists,
          into: into,
          audience: audience,
          fileCategories: fileCategories,
          categoryId: category,
          withDone: withDone,
          images: images);
    });
    if (into != null && result.items.isEmpty) return listGone();
    // In einer zugeklappten Gruppe wären sie sonst nicht zu sehen.
    for (final group in result.groups) {
      await state.setCollapsed(group, false);
    }
    // Beim Schließen ist das Fenster noch kurz da, aber nicht mehr aktiv.
    if (mounted && (route?.isActive ?? false)) {
      setState(() => _result = result);
      return false;
    }
    // Das Fenster ist schon zu, dann wenigstens unten.
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(
            ['${_imported(result)}.', ..._losses(result)].join(' ')),
        persist: false,
        action: SnackBarAction(
            label: 'Rückgängig', onPressed: () => state.update(result.undo)),
      ));
    return false;
  }

  static String _imported(ImportResult result) => result.lists.length > 1
      ? '${result.lists.length} Listen mit '
          '${_withEntries(result.items.length)} importiert'
      : result.items.isEmpty
          ? 'Liste importiert'
          : '${_entries(result.items.length)} importiert';

  /// Was beim Import wegfiel oder sich änderte, je ein Satz.
  List<String> _losses(ImportResult result) => [
        if (_leftOut > 0)
          _leftOut == 1
              ? '1 erledigter Eintrag blieb weg.'
              : '$_leftOut erledigte Einträge blieben weg.',
        if (result.shortened > 0)
          'Bei ${_withEntries(result.shortened)} war der Inhalt zu lang und '
              'ist gekürzt.',
        if (_brokenImages > 0)
          _brokenImages == 1
              ? '1 Bild ließ sich nicht lesen und fehlt.'
              : '$_brokenImages Bilder ließen sich nicht lesen und fehlen.',
        if (result.unknownPeople.isNotEmpty)
          'Hier gibt es keine Person mit dem Namen '
              '${result.unknownPeople.join(', ')}, die Zuordnung entfällt.',
      ];

  Future<void> _undo(ImportResult result) async {
    if (_undoing) return;
    setState(() => _undoing = true);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final route = ModalRoute.of(context);
    var text = 'Import zurückgenommen';
    try {
      await context.read<AppState>().update(result.undo);
      // Sonst träfe es die Seite darunter.
      if (route?.isCurrent ?? false) navigator.pop();
    } catch (e) {
      debugPrint('Import nicht zurückgenommen: $e');
      text = 'Das hat nicht geklappt. Ist der Speicher voll?';
      if (mounted) setState(() => _undoing = false);
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _open(PlannerList list) {
    final navigator = Navigator.of(context)..pop();
    // Von dort kam man gerade.
    if (list.id == widget.into) return;
    navigator.push(MaterialPageRoute<void>(
        builder: (_) => ListScreen(listId: list.id)));
  }

  /// Was angekommen ist, wo es steht und was dabei wegfiel.
  Widget _done(BuildContext context, ImportResult result) {
    final data = context.watch<AppState>().data;
    final theme = Theme.of(context);
    final items = result.items.where((i) => data.table(Kind.item)[i.id] != null);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Importieren', style: TextStyle(fontSize: 20)),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: FilledButton(
                onPressed: _undoing ? null : () => Navigator.pop(context),
                child: const Text('Fertig')),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Icon(Icons.check_circle_outline,
              size: 56, color: theme.colorScheme.primary),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(_imported(result),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge),
          ),
          const SizedBox(height: 20),
          for (final id in {
            for (final l in result.lists) l.id,
            for (final i in items) i.listId,
          })
            if (data.list(id) case final list?)
              Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: ListIcon(list.icon),
                  title: Text(list.name),
                  subtitle: Text([
                    if (placeOf(data, list) case final place
                        when place.isNotEmpty)
                      place,
                    _entries(items.where((i) => i.listId == id).length),
                  ].join(' · ')),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      if (list.audience != Audience.family)
                        AudienceIcon(list.audience),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                  onTap: _undoing ? null : () => _open(list),
                ),
              ),
          for (final note in _losses(result))
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  Icon(Icons.info_outline,
                      size: 20, color: theme.colorScheme.onSurfaceVariant),
                  Expanded(child: Text(note)),
                ],
              ),
            ),
          const SizedBox(height: 20),
          Center(
            child: TextButton.icon(
              onPressed: _undoing ? null : () => _undo(result),
              icon: const Icon(Icons.undo),
              label: const Text('Import rückgängig machen'),
            ),
          ),
        ],
      ),
    );
  }

  /// Was außer Text noch an den Einträgen von [lists] steht.
  static String _details(List<TransferList> lists) {
    final items = [for (final l in lists) ...l.items];
    int count(bool Function(TransferItem i) test) => items.where(test).length;
    final steps = items.fold(0, (n, i) => n + i.steps.length);
    return [
      for (final (n, one, many) in [
        (count((i) => i.due != null), 'Termin', 'Termine'),
        (count((i) => i.repeat != null), 'Wiederholung', 'Wiederholungen'),
        (steps, 'Unteraufgabe', 'Unteraufgaben'),
        (count((i) => i.tags.isNotEmpty), 'mit Tag', 'mit Tag'),
        (count((i) => i.note.isNotEmpty), 'Notiz', 'Notizen'),
        (items.fold(0, (n, i) => n + i.links.length), 'Link', 'Links'),
        (items.fold(0, (n, i) => n + i.images.length), 'Bild', 'Bilder'),
      ])
        if (n > 0) '$n ${n == 1 ? one : many}',
    ].join(', ');
  }

  List<Widget> _preview(BuildContext context, ImportSource source) {
    final state = context.watch<AppState>();
    final data = state.data;
    final theme = Theme.of(context);
    final several = source.lists.length > 1;
    final done = source.lists
        .where(_chosen.contains)
        .fold(0, (n, l) => n + l.done);
    // Inzwischen auf einem anderen Gerät gelöscht?
    final into = data.list(_into)?.id;
    String count(TransferList l) => [
          _entries(l.items.length),
          if (l.done > 0) '${l.done} erledigt',
        ].join(', ');
    return [
      Row(
        spacing: 12,
        children: [
          Icon(Icons.check_circle_outline, color: theme.colorScheme.primary),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Erkannt: ${source.format}',
                    style: theme.textTheme.titleMedium),
                if (_details(source.lists) case final details
                    when details.isNotEmpty)
                  Text(details, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
      if (several)
        Column(children: [
          for (final l in source.lists)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              secondary: ListIcon(l.icon ?? 'list'),
              title: Text(l.name.isEmpty ? 'Ohne Namen' : l.name),
              subtitle: Text([
                count(l),
                if (_fileCategories && (l.category?.isNotEmpty ?? false))
                  l.category!,
              ].join(' · ')),
              value: _chosen.contains(l),
              onChanged: (on) => setState(() {
                on! ? _chosen.add(l) : _chosen.remove(l);
                on ? _unticked.remove(l.name) : _unticked.add(l.name);
                _error = null;
              }),
            ),
        ])
      else
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(count(source.lists.single),
                    style: theme.textTheme.titleSmall),
                for (final i in source.lists.single.items
                    .take(_all ? source.lists.single.items.length : 5))
                  Text(
                      '${i.done ? '☑' : '☐'} ${i.text}'
                      '${i.steps.isEmpty ? '' : ' (${i.steps.length} '
                          '${i.steps.length == 1 ? 'Unteraufgabe' : 'Unteraufgaben'})'}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                if (source.lists.single.items.length > 5)
                  TextButton(
                    onPressed: () => setState(() => _all = !_all),
                    child: Text(_all ? 'Weniger anzeigen' : 'Alle anzeigen'),
                  ),
              ],
            ),
          ),
        ),
      if (source.skipped > 0)
        Text(
            source.skipped == 1
                ? '1 Zeile gehört zu keinem Eintrag und bleibt weg.'
                : '${source.skipped} Zeilen gehören zu keinem Eintrag und '
                    'bleiben weg.',
            style: theme.textTheme.bodySmall),
      if (done > 0)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Erledigte mitnehmen'),
          value: _withDone,
          onChanged: (v) => setState(() {
            _withDone = v;
            _error = null;
          }),
        ),
      PickerField(
        label: 'Wohin?',
        icon: Icons.drive_file_move_outlined,
        value: switch (data.list(into)) {
          null => several ? 'Neue Listen' : 'Neue Liste',
          final l => [
              l.name,
              if (placeOf(data, l) case final place when place.isNotEmpty)
                place,
              if (l.audience != Audience.family) l.audience.label,
            ].join(' · '),
        },
        onTap: _pickTarget,
      ),
      if (data.list(into) case final target?
          when needsTags(target, _chosen.toList(), withDone: _withDone))
        Text('In „${target.name}“ werden dafür Tags eingeschaltet.',
            style: theme.textTheme.bodySmall),
      if (into == null) ...[
        if (!several)
          TextField(
            controller: _name,
            onChanged: (_) => setState(() => _nameChosen = true),
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
                labelText: 'Name',
                hintText: 'Importierte Liste',
                prefixIcon: ListIcon(source.lists.single.icon ?? 'list')),
          ),
        if (AudiencePicker.offered(state, null))
          AudiencePicker(
            title: several ? 'Wer sieht die Listen?' : 'Wer sieht die Liste?',
            value: _audience,
            hint: ' Kategorien sehen weiterhin alle.',
            onChanged: (a) => setState(() {
              _audience = a;
              _audienceChosen = true;
            }),
          ),
        const Text('Kategorie'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (source.lists.any((l) => l.category?.isNotEmpty ?? false))
              ChoiceChip(
                label: const Text('Wie in der Datei'),
                selected: _fileCategories,
                onSelected: (_) => setState(() {
                  _fileCategories = _categoryChosen = true;
                }),
              ),
            ChoiceChip(
              label: const Text('Ohne'),
              selected: !_fileCategories && data.category(_category) == null,
              onSelected: (_) => setState(() {
                _categoryChosen = true;
                _fileCategories = false;
                _category = null;
              }),
            ),
            for (final c in data.categories)
              ChoiceChip(
                avatar: ListIcon(c.icon),
                showCheckmark: false,
                label: Text(c.name),
                selected: !_fileCategories && _category == c.id,
                onSelected: (_) => setState(() {
                  _categoryChosen = true;
                  _fileCategories = false;
                  _category = c.id;
                }),
              ),
          ],
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_result case final result?) return _done(context, result);
    final plan = _plan(context.watch<AppState>().data);
    return EditorFrame(
      title: 'Importieren',
      footer: _progress == null && plan == null
          ? null
          : _Status(plan: plan, progress: _progress),
      saveLabel: 'Importieren',
      onSave: _import,
      // Während des Imports steht die Auswahl fest.
      children: [
        if (_reading) const LinearProgressIndicator(),
        FilledButton.tonalIcon(
          onPressed: _reading ? null : _pick,
          icon: const Icon(Icons.upload_file_outlined),
          label: Text(_reading ? 'Datei wird gelesen …' : _file ?? 'Datei wählen',
              overflow: TextOverflow.ellipsis),
        ),
        TextField(
          controller: _text,
          minLines: 2,
          maxLines: 6,
          onChanged: _typed,
          decoration: const InputDecoration(
              labelText: 'Oder Text einfügen',
              hintText: 'Zum Beispiel eine Liste aus einer Nachricht',
              alignLabelWithHint: true),
        ),
        if (_error case final error?)
          Row(
            spacing: 12,
            children: [
              Icon(Icons.error_outline, color: theme.colorScheme.error),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(error,
                      style: TextStyle(color: theme.colorScheme.error)),
                ),
              ),
            ],
          ),
        if (_source case final source?)
          ..._preview(context, source)
        else
          Text(
              'Geht mit Listen aus Tarno Link, Microsoft To Do, Todoist, '
              'TickTick, Google Tasks, Google Notizen, Trello, Asana und '
              'iCalendar (Apple Erinnerungen, Nextcloud), dazu mit Markdown, '
              'CSV und einfachem Text. Auch als ZIP-Datei.',
              style: theme.textTheme.bodySmall),
      ].map((w) => AbsorbPointer(absorbing: _progress != null, child: w))
          .toList(),
    );
  }
}

/// Unten im Formular: was der Import tun wird, und während er läuft, wie weit
/// er ist.
class _Status extends StatelessWidget {
  const _Status({this.plan, this.progress});

  final String? plan;
  final ({String text, double? value})? progress;

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (progress case final progress?)
                LinearProgressIndicator(value: progress.value),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                child: Text(progress?.text ?? plan ?? ''),
              ),
            ],
          ),
        ),
      );
}
