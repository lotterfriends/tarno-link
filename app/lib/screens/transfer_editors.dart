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
import '../widgets/save_pdf.dart';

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
        continue;
      }
      final ready = bytes.length > 3 &&
          bytes[0] == 0xff &&
          bytes[1] == 0xd8 &&
          bytes.length <= itemPhoto.maxBytes;
      final jpeg = ready ? image : await preparePhoto(bytes, itemPhoto);
      if (jpeg != null) jpegs.add(jpeg);
    }
    return NewItemImage.all(jpegs);
  }

  Future<bool> _import() async {
    final source = _source;
    if (source == null || _chosen.isEmpty) {
      setState(() => _error ??= source == null
          ? 'Bitte eine Datei wählen oder Text einfügen'
          : 'Bitte mindestens eine Liste wählen');
      return false;
    }
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    if (_into != null && state.data.list(_into) == null) {
      setState(() => _into = null);
      messenger.showSnackBar(const SnackBar(
          content: Text('Die Liste gibt es nicht mehr. Bitte wähle neu, '
              'wohin die Einträge sollen.')));
      return false;
    }
    if (_into == null && !state.canUse(_audience)) {
      // Das Konto ist inzwischen ein Kinderkonto.
      setState(() => _audience = Audience.personal);
      messenger.showSnackBar(const SnackBar(
          content: Text('Listen nur für Eltern kann dein Konto nicht mehr '
              'anlegen. Bitte wähle neu, wer die Liste sieht.')));
      return false;
    }
    final lists = source.lists.where(_chosen.contains).toList();
    if (source.lists.length == 1 && _into == null) {
      lists.single.name = _name.text.trim();
    }
    final images = <TransferItem, List<NewItemImage>>{};
    for (final l in lists) {
      for (final i in l.items) {
        if (i.images.isEmpty) continue;
        final owner = imageOwner(l, i, withDone: _withDone);
        if (owner != null) images[owner] = await _imagesOf(i);
      }
    }
    late ImportResult result;
    await state.update(images: {
      for (final i in images.values.expand((i) => i)) ...i.contents,
    }, (d) {
      result = addLists(d, lists,
          into: _into,
          audience: _audience,
          fileCategories: _fileCategories,
          categoryId: _category,
          withDone: _withDone,
          images: images);
    });
    // In einer zugeklappten Gruppe wären sie sonst nicht zu sehen.
    for (final group in result.groups) {
      await state.setCollapsed(group, false);
    }
    final what = result.lists.length > 1
        ? '${result.lists.length} Listen mit '
            '${_withEntries(result.items.length)}'
        : result.items.isEmpty
            ? 'Liste'
            : _entries(result.items.length);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('$what importiert'
            '${result.shortened == 0 ? '' : ', bei ${result.shortened} davon '
                'war der Inhalt zu lang und ist gekürzt'}'),
        persist: false,
        action: SnackBarAction(
            label: 'Rückgängig', onPressed: () => state.update(result.undo)),
      ));
    return true;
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
      Text('Erkannt: ${source.format}', style: theme.textTheme.titleMedium),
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
                for (final i in source.lists.single.items.take(5))
                  Text(
                      '${i.done ? '☑' : '☐'} ${i.text}'
                      '${i.steps.isEmpty ? '' : ' (${i.steps.length} '
                          '${i.steps.length == 1 ? 'Unteraufgabe' : 'Unteraufgaben'})'}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                if (source.lists.single.items.length > 5)
                  Text('und ${source.lists.single.items.length - 5} weitere',
                      style: theme.textTheme.bodySmall),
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
          onChanged: (v) => setState(() => _withDone = v),
        ),
      DropdownButtonFormField<String?>(
        // Verschwindet die Liste, gilt wieder die Vorgabe.
        key: ValueKey(into),
        initialValue: into,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Wohin?'),
        items: [
          DropdownMenuItem(
              child: Text(several ? 'Neue Listen' : 'Neue Liste')),
          for (final l in data.lists)
            DropdownMenuItem(
                value: l.id,
                child: Text(l.name, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (id) => setState(() => _into = id),
      ),
      if (data.list(into) case final target?
          when needsTags(target, _chosen.toList(), withDone: _withDone))
        Text('In „${target.name}“ werden dafür Tags eingeschaltet.',
            style: theme.textTheme.bodySmall),
      if (into == null) ...[
        if (!several)
          TextField(
            controller: _name,
            onChanged: (_) => _nameChosen = true,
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
    return EditorFrame(
      title: 'Importieren',
      saveLabel: 'Importieren',
      onSave: _import,
      children: [
        FilledButton.tonalIcon(
          onPressed: _reading ? null : _pick,
          icon: const Icon(Icons.upload_file_outlined),
          label: Text(_reading ? 'Moment …' : _file ?? 'Datei wählen',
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
          Text(error, style: TextStyle(color: theme.colorScheme.error)),
        if (_source case final source?)
          ..._preview(context, source)
        else
          Text(
              'Geht mit Listen aus Tarno Link, Microsoft To Do, Todoist, '
              'TickTick, Google Tasks, Google Notizen, Trello, Asana und '
              'iCalendar (Apple Erinnerungen, Nextcloud), dazu mit Markdown, '
              'CSV und einfachem Text. Auch als ZIP-Datei.',
              style: theme.textTheme.bodySmall),
      ],
    );
  }
}
