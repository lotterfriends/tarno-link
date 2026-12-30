import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../icons.dart';
import '../models.dart';
import '../sync/sync_service.dart';
import '../wall_time.dart';
import '../widgets/common.dart';

/// Grenzen je Eingabe. Ob alles zusammen in einen Datensatz passt, prüft beim
/// Speichern [_fits].
const _maxFields = 20;
const _maxOptions = 20;
const _maxFieldName = 200;
const _maxHelp = 2000;
const _maxOptionsText = 3000;
const _maxText = 10000;

/// Passt [e] in einen Datensatz? Sonst steht unten, dass [what] zu lang ist.
bool _fits(BuildContext context, Entity e, String what) {
  if (SyncService.fits(e)) return true;
  ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$what ist zu lang. Bitte kürze die Texte.')));
  return false;
}

/// Eingaben zu einem Feld im [DiaryEditor].
class _FieldDraft {
  _FieldDraft([this.old])
      : id = old?.id ?? newId(),
        name = TextEditingController(text: old?.name),
        options = TextEditingController(text: old?.options.join('\n')),
        help = TextEditingController(text: old?.help),
        type = old?.type ?? FieldType.text,
        open = old == null;

  /// Wie es gespeichert ist; `null` = neu.
  final DiaryField? old;
  final String id;
  final TextEditingController name;
  final TextEditingController options;
  final TextEditingController help;
  FieldType type;

  /// Aufgeklappt. Zugeklappt lassen sich die Felder besser verschieben.
  bool open;
  String? nameError;
  String? optionsError;

  /// Je Zeile eine. In nur einer Zeile trennen Kommas, sonst gehören sie zum
  /// Text.
  List<String> get optionList => {
        for (final o in options.text.trim().split(
            options.text.trim().contains('\n') ? '\n' : ','))
          if (o.trim().isNotEmpty) o.trim(),
      }.toList();

  bool validate() {
    nameError = name.text.trim().isEmpty ? 'Bitte einen Namen eingeben' : null;
    final count = optionList.length;
    optionsError = type != FieldType.choice
        ? null
        : count < 2
            ? 'Mindestens zwei, eine je Zeile oder mit Komma getrennt'
            : count > _maxOptions
                ? 'Höchstens $_maxOptions'
                : null;
    final ok = nameError == null && optionsError == null;
    if (!ok) open = true;
    return ok;
  }

  DiaryField get field => DiaryField(
        id: id,
        // Mehrzeilig eingeben lässt er sich nur, damit man ihn ganz sieht.
        name: name.text.trim().replaceAll(RegExp(r'\s+'), ' '),
        type: type,
        options: type == FieldType.choice ? optionList : const [],
        help: help.text.trim(),
      );

  void dispose() {
    name.dispose();
    options.dispose();
    help.dispose();
  }
}

/// Tagebuch anlegen oder ändern.
class DiaryEditor extends StatefulWidget {
  const DiaryEditor(
      {super.key, this.diary, required this.personId, this.onSaved});

  final Diary? diary;
  final String personId;

  /// Bekommt die ID des gespeicherten Tagebuchs. Sie ändert sich, wenn sich
  /// ändert, wer es sieht.
  final ValueChanged<String>? onSaved;

  @override
  State<DiaryEditor> createState() => _DiaryEditorState();
}

class _DiaryEditorState extends State<DiaryEditor> {
  late final _old = widget.diary;
  late final _name = TextEditingController(text: _old?.name);
  late String _icon = _old?.icon ?? Diary.defaultIcon;
  late Audience _audience = _old?.audience ?? Audience.family;
  late final _fields = [
    for (final f in _old?.fields ?? const <DiaryField>[]) _FieldDraft(f),
  ];
  final _removed = <_FieldDraft>[];
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    for (final f in [..._fields, ..._removed]) {
      f.dispose();
    }
    super.dispose();
  }

  /// Steht in einem Eintrag schon etwas zu [f]?
  bool _used(_FieldDraft f) =>
      _old != null &&
      f.old != null &&
      context
          .read<AppState>()
          .data
          .diaryEntriesOf(_old.id)
          .any((e) => e.values.containsKey(f.id));

  Future<void> _removeField(_FieldDraft f) async {
    if (_used(f) &&
        !await confirmDelete(context,
            title: 'Feld „${f.old?.name}“ löschen?',
            text: 'Was dort eingetragen ist, wird nach dem Speichern nicht '
                'mehr angezeigt.')) {
      return;
    }
    if (!mounted) return;
    // Die Eingabefelder hängen noch bis zum nächsten Bild daran.
    setState(() {
      _fields.remove(f);
      _removed.add(f);
    });
  }

  Future<bool> _save() async {
    final name = _name.text.trim();
    // Alle prüfen, nicht nur bis zum ersten Fehler.
    final fieldsOk = _fields.map((f) => f.validate()).toList();
    setState(() => _error = name.isEmpty ? 'Bitte einen Namen eingeben' : null);
    if (_error != null || fieldsOk.contains(false)) return false;
    final state = context.read<AppState>();
    final diary = Diary(
      id: _old?.id ?? newListId(_audience),
      sort: _old?.sort ?? newSort(),
      personId: widget.personId,
      name: name,
      icon: _icon,
      fields: [for (final f in _fields) f.field],
      former: _old?.former ?? const [],
    );
    if (!_fits(context, diary, 'Das Tagebuch')) return false;
    if (!state.canUse(_audience)) {
      // Das Konto ist inzwischen ein Kinderkonto.
      setState(() => _audience = Audience.personal);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Tagebücher nur für Eltern kann dein Konto nicht mehr '
              'anlegen. Bitte wähle neu, wer das Tagebuch sieht.')));
      return false;
    }
    if (!await confirmAudience(context,
        from: _old?.audience, to: _audience,
        what: '„$name“ mit allen Einträgen')) {
      return false;
    }
    String? id;
    // In einem Schritt, siehe ListEditor.
    await state.update((d) {
      if (_old != null && d.diary(_old.id) == null) return;
      d.put(diary);
      id = d.setDiaryAudience(diary, _audience);
    });
    if (id == null) {
      // Auf einem anderen Gerät gelöscht, oder andere sehen es jetzt.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Dieses Tagebuch gibt es so nicht mehr, die '
                'Änderung wurde nicht gespeichert.')));
      }
      return false;
    }
    widget.onSaved?.call(id!);
    return true;
  }

  Future<bool> _delete() async {
    final state = context.read<AppState>();
    if (!await confirmDelete(context,
        title: 'Tagebuch löschen?',
        text: '„${_old!.name}“ wird mit allen Einträgen '
            '${switch (_old.audience) {
          Audience.family => 'bei allen ',
          Audience.parents => 'bei allen Eltern ',
          Audience.personal => '',
        }}gelöscht.')) {
      return false;
    }
    await state.delete(_old);
    return true;
  }

  Widget _field(_FieldDraft f, int index) => Padding(
        key: ObjectKey(f),
        padding: EdgeInsets.only(top: index == 0 ? 0 : 12),
        child: Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: f.open ? _openField(f, index) : _closedField(f, index),
        ),
      );

  /// Griff zum Verschieben; ohne zweites Feld nur Abstand.
  Widget _handle(int index) => _fields.length < 2
      ? const SizedBox(width: 12)
      : ReorderableDragStartListener(
          index: index,
          child: const MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Tooltip(
              message: 'Feld verschieben',
              // Ziehen soll sofort gehen, nicht erst den Hinweis zeigen.
              triggerMode: TooltipTriggerMode.manual,
              // Vorgelesen bietet die Liste eigene Aktionen zum Verschieben an.
              excludeFromSemantics: true,
              child: SizedBox.square(
                  dimension: 48, child: Icon(Icons.drag_indicator)),
            ),
          ),
        );

  Widget _closedField(_FieldDraft f, int index) => InkWell(
        onTap: () => setState(() => f.open = true),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              _handle(index),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        f.name.text.trim().isEmpty
                            ? 'Ohne Namen'
                            : f.name.text.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    Text(f.type.label,
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox.square(
                  dimension: 48, child: Icon(Icons.expand_more)),
            ],
          ),
        ),
      );

  Widget _openField(_FieldDraft f, int index) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _handle(index),
                Expanded(
                  child: TextField(
                    controller: f.name,
                    maxLength: _maxFieldName,
                    minLines: 1,
                    maxLines: null,
                    keyboardType: TextInputType.text,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                        labelText: 'Name des Felds',
                        hintText: 'z. B. Stärke',
                        counterText: '',
                        errorText: f.nameError),
                  ),
                ),
                IconButton(
                  tooltip: 'Feld zuklappen',
                  icon: const Icon(Icons.expand_less),
                  onPressed: () => setState(() => f.open = false),
                ),
              ],
            ),
            _inset(
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in FieldType.values)
                    ChoiceChip(
                      showCheckmark: false,
                      label: Text(t.label),
                      selected: f.type == t,
                      onSelected: (_) => setState(() => f.type = t),
                    ),
                ],
              ),
            ),
            if (f.old != null && f.type != f.old!.type && _used(f))
              _inset(
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    const Icon(Icons.info_outline, size: 20),
                    Expanded(
                      child: Text(
                          'Bisherige Antworten bleiben stehen. Passen sie '
                          'nicht zur neuen Art, musst du sie eventuell neu '
                          'eintragen.',
                          style: Theme.of(context).textTheme.bodySmall),
                    ),
                  ],
                ),
              ),
            if (f.type == FieldType.choice)
              _inset(
                TextField(
                  controller: f.options,
                  minLines: 1,
                  maxLines: null,
                  maxLength: _maxOptionsText,
                  decoration: InputDecoration(
                      labelText: 'Zur Auswahl',
                      hintText: 'leicht, mittel, stark',
                      helperText: 'Eine je Zeile oder mit Komma getrennt',
                      helperMaxLines: 2,
                      errorMaxLines: 2,
                      counterText: '',
                      errorText: f.optionsError),
                ),
              ),
            _inset(
              TextField(
                controller: f.help,
                minLines: 1,
                maxLines: null,
                maxLength: _maxHelp,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                    labelText: 'Beschreibung (optional)',
                    hintText: 'Hilfe zum Ausfüllen',
                    counterText: ''),
              ),
            ),
            TextButton.icon(
              icon: const Icon(Icons.delete_outline),
              label: const Text('Feld löschen'),
              onPressed: () => _removeField(f),
            ),
          ],
        ),
      );

  Widget _inset(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12), child: child);

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return EditorFrame(
      title: _old == null ? 'Neues Tagebuch' : 'Tagebuch',
      onSave: _save,
      onDelete: _old == null ? null : _delete,
      // Reihenfolge wie auf dem Bildschirm.
      // ignore: sort_child_properties_last
      children: [
        TextField(
          controller: _name,
          autofocus: _old == null,
          maxLength: 100,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
              labelText: 'Name',
              hintText: 'z. B. Bauchschmerzen',
              counterText: '',
              prefixIcon: ListIcon(_icon),
              errorText: _error),
        ),
        if (AudiencePicker.offered(state, _old?.audience))
          AudiencePicker(
            title: 'Wer sieht das Tagebuch?',
            value: _audience,
            old: _old?.audience,
            onChanged: (a) => setState(() => _audience = a),
          ),
        const Text('Felder je Eintrag'),
        Text('Datum, Uhrzeit und Notiz hat jeder Eintrag schon.',
            style: Theme.of(context).textTheme.bodySmall),
      ],
      sliver: _fields.isEmpty
          ? null
          : SliverReorderableList(
              itemCount: _fields.length,
              itemBuilder: (_, i) => _field(_fields[i], i),
              onReorderStart: (_) => FocusScope.of(context).unfocus(),
              onReorderItem: (from, to) => setState(
                  () => _fields.insert(to, _fields.removeAt(from))),
            ),
      after: [
        if (_fields.length < _maxFields)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('Feld hinzufügen'),
              onPressed: () => setState(() => _fields.add(_FieldDraft())),
            ),
          ),
        const Text('Icon'),
        IconPicker(
            value: _icon, onChanged: (v) => setState(() => _icon = v)),
      ],
    );
  }
}

/// Eintrag eines Tagebuchs anlegen oder ändern.
class DiaryEntryEditor extends StatefulWidget {
  const DiaryEntryEditor({super.key, required this.diary, this.entry});

  final Diary diary;
  final DiaryEntry? entry;

  @override
  State<DiaryEntryEditor> createState() => _DiaryEntryEditorState();
}

class _DiaryEntryEditorState extends State<DiaryEntryEditor> {
  late final _old = widget.entry;
  late DateTime _at = _old?.at ?? wallNow();
  late bool _hasTime = _old?.hasTime ?? true;
  late final _note = TextEditingController(text: _old?.note);

  /// Werte der Felder, die angetippt werden. Was nicht mehr zur Art eines
  /// Felds passt, bleibt, bis etwas Neues eingetragen ist.
  late final _values = {
    ...?_old?.values,
    for (final f in widget.diary.fields)
      if (_old?.values[f.id] case final v?) f.id: fieldValueFor(f, v) ?? v,
  };

  /// Eingaben der Felder, in die geschrieben wird.
  late final _texts = {
    for (final f in widget.diary.fields)
      if (f.type == FieldType.text || f.type == FieldType.number)
        f.id: TextEditingController(
            text: switch (_values[f.id]) {
          // Ohne Tausenderpunkte, damit es sich wieder lesen lässt.
          final num n => '$n'.replaceAll('.', ','),
          final String s when f.type == FieldType.text => s,
          _ => '',
        }),
  };
  final _errors = <String, String>{};
  bool _future = false;

  @override
  void dispose() {
    _note.dispose();
    for (final c in _texts.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDay() async {
    final d = await pickDay(context, _at,
        last: _at.isAfter(today()) ? _at : today());
    if (d == null || !mounted) return;
    setState(() =>
        _at = d.add(Duration(hours: _at.hour, minutes: _at.minute)));
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(_hasTime ? _at : wallNow()));
    if (t == null || !mounted) return;
    setState(() {
      _at = dayOf(_at).add(Duration(hours: t.hour, minutes: t.minute));
      _hasTime = true;
    });
  }

  Future<bool> _save() async {
    final values = {..._values};
    _errors.clear();
    for (final f in widget.diary.fields) {
      final text = _texts[f.id]?.text.trim();
      if (text == null) continue;
      final value = text.isEmpty
          ? null
          : f.type == FieldType.number
              ? parseNumber(text)
              : text;
      if (value != null) {
        values[f.id] = value;
      } else if (text.isEmpty) {
        if (!_outdated(f)) values.remove(f.id);
      } else {
        _errors[f.id] = 'Bitte eine Zahl eingeben, z. B. 7,5';
      }
    }
    setState(() => _future =
        (_hasTime ? _at : dayOf(_at)).isAfter(wallNow()));
    if (_errors.isNotEmpty || _future) return false;
    final entry = DiaryEntry(
      id: _old?.id ?? newId(),
      sort: _old?.sort ?? newSort(),
      diaryId: widget.diary.id,
      at: _hasTime ? _at : dayOf(_at),
      hasTime: _hasTime,
      note: _note.text.trim(),
      values: values,
    );
    if (!_fits(context, entry, 'Der Eintrag')) return false;
    var saved = false;
    await context.read<AppState>().update((d) {
      saved = d.diary(entry.diaryId) != null;
      if (saved) d.put(entry);
    });
    if (!saved && mounted) {
      // Auf einem anderen Gerät gelöscht, oder andere sehen es jetzt.
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Dieses Tagebuch gibt es nicht mehr, der Eintrag '
              'wurde nicht gespeichert.')));
    }
    return saved;
  }

  Future<bool> _delete() async {
    final state = context.read<AppState>();
    if (!await confirmDelete(context, title: 'Eintrag löschen?')) return false;
    await state.delete(_old!);
    return true;
  }

  /// Passt der Wert nicht zur Art des Felds, weil sie geändert wurde?
  bool _outdated(DiaryField f) => switch (_values[f.id]) {
        null => false,
        final v => fieldValueFor(f, v) == null,
      };

  /// Auswahl per Antippen; noch einmal antippen nimmt sie zurück.
  Widget _chips(DiaryField f, List<(Object, String)> choices) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (value, label) in choices)
            ChoiceChip(
              showCheckmark: false,
              // Sonst schneidet der Chip lange Texte ab.
              label: Text(label, softWrap: true, maxLines: 20),
              selected: _values[f.id] == value,
              onSelected: (on) => setState(
                  () => on ? _values[f.id] = value : _values.remove(f.id)),
            ),
        ],
      );

  /// Name und Beschreibung stehen über der Eingabe: Als deren Beschriftung
  /// würden sie nach einer Zeile abgeschnitten.
  Widget _field(DiaryField f) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(f.name),
          if (f.help.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(f.help,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
          const SizedBox(height: 8),
          Semantics(label: f.name, child: _input(f)),
        ],
      );

  Widget _input(DiaryField f) => switch (f.type) {
        FieldType.yesNo => _chips(f, [
            (true, 'Ja'),
            (false, 'Nein'),
            if (_outdated(f)) _before(f),
          ]),
        FieldType.choice => _chips(f, [
            for (final o in f.options) (o, o),
            // Steht inzwischen nicht mehr zur Auswahl.
            if (_values[f.id] case final v? when !f.options.contains(v))
              (v, formatFieldValue(v)),
          ]),
        FieldType.text => TextField(
            controller: _texts[f.id],
            minLines: 1,
            maxLines: null,
            maxLength: _maxText,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(counterText: ''),
          ),
        FieldType.number => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              if (_outdated(f)) _chips(f, [_before(f)]),
              TextField(
                controller: _texts[f.id],
                keyboardType: const TextInputType.numberWithOptions(
                    decimal: true, signed: true),
                decoration: InputDecoration(errorText: _errors[f.id]),
              ),
            ],
          ),
      };

  /// Die nicht mehr passende Antwort. Abwählen entfernt sie.
  (Object, String) _before(DiaryField f) =>
      (_values[f.id]!, 'Bisher: ${formatFieldValue(_values[f.id]!)}');

  @override
  Widget build(BuildContext context) => EditorFrame(
        title: _old == null ? 'Neuer Eintrag' : 'Eintrag',
        onSave: _save,
        onDelete: _old == null ? null : _delete,
        children: [
          Text(widget.diary.name,
              style: Theme.of(context).textTheme.titleMedium),
          PickerField(
            label: 'Datum',
            icon: Icons.event_outlined,
            value: formatDateLong(_at),
            onTap: _pickDay,
          ),
          PickerField(
            label: 'Uhrzeit',
            icon: Icons.schedule,
            value: _hasTime ? formatTime(_at) : null,
            onTap: _pickTime,
            onClear: () => setState(() => _hasTime = false),
          ),
          if (_future)
            Text('Der Eintrag liegt in der Zukunft.',
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          for (final f in widget.diary.fields) _field(f),
          TextField(
            controller: _note,
            minLines: 3,
            maxLines: null,
            maxLength: _maxText,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
                labelText: 'Notiz (optional)',
                alignLabelWithHint: true,
                counterText: ''),
          ),
        ],
      );
}
