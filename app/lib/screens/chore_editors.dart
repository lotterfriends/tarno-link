import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../chores.dart';
import '../format.dart';
import '../item_repeat.dart';
import '../models.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/repeat_picker.dart';

final _pointsFormat = [
  FilteringTextInputFormatter.digitsOnly,
  LengthLimitingTextInputFormatter(6),
];

/// Haushaltsaufgabe anlegen oder ändern.
class ChoreEditor extends StatefulWidget {
  const ChoreEditor({super.key, this.chore});

  final Chore? chore;

  @override
  State<ChoreEditor> createState() => _ChoreEditorState();
}

class _ChoreEditorState extends State<ChoreEditor> {
  late final _old = widget.chore;
  late final _title = TextEditingController(text: _old?.title);
  late final _points =
      TextEditingController(text: '${_old?.points ?? Chore.defaultPoints}');
  late final _note = TextEditingController(text: _old?.note);

  late DateTime _due;

  /// Gilt [_due]? Sonst bleibt, was ohnehin ansteht, bei einer erledigten
  /// einmaligen Aufgabe also nichts.
  late bool _planned = _old == null;
  late final bool _finished;
  late ItemRepeat? _repeat =
      _old == null ? ItemRepeat(RepeatUnit.week).startingAt(_due) : _old.repeat;
  late bool _fromDone = _old?.fromDone ?? false;

  /// Hat jemand [_fromDone] selbst gewählt?
  late bool _fromDoneSet = _old != null;
  late Set<String> _people;
  String? _titleError;
  String? _pointsError;

  @override
  void initState() {
    super.initState();
    final data = context.read<AppState>().data;
    final old = _old;
    final open = data.openChore(old?.id ?? '');
    _finished = old != null && open == null;
    _due = open?.due ?? today();
    _people = {
      if (old != null)
        for (final p in data.choreAssignees(old)) p.id,
    };
  }

  @override
  void dispose() {
    _title.dispose();
    _points.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Mehrere Wochentage gehen nur im festen Takt.
  bool get _canCountFromDone =>
      _repeat != null && _repeat!.weekdays.length < 2;

  Future<void> _pickDue() async {
    final d = await pickDay(context, _due);
    if (d == null) return;
    setState(() {
      _planned = true;
      _due = d;
      _repeat = _repeat?.startingAt(d);
    });
  }

  Future<void> _pickRepeat(BuildContext field) async {
    final r = await pickRepeat(field, current: _repeat, start: _due);
    if (r == null) return;
    setState(() {
      final first = r.firstFrom(_due);
      _repeat = r.startingAt(first, before: _repeat);
      if (first != _due || _finished) _planned = true;
      _due = first;
      if (!_fromDoneSet) _fromDone = r.unit == RepeatUnit.day;
    });
  }

  Future<bool> _save() async {
    final title = _title.text.trim();
    final points = int.tryParse(_points.text);
    setState(() {
      _titleError = title.isEmpty ? 'Bitte einen Namen eingeben' : null;
      _pointsError = points == null || points > Chore.maxPoints
          ? 'Bitte eine Zahl bis ${formatNumber(Chore.maxPoints)} eingeben'
          : null;
    });
    if (_titleError != null || _pointsError != null) return false;
    final chore = Chore(
      id: _old?.id ?? newId(),
      sort: _old?.sort ?? newSort(),
      title: title,
      points: points!,
      due: _due,
      repeat: _repeat,
      fromDone: _canCountFromDone && _fromDone,
      personIds: _people.toList(),
      note: _note.text.trim(),
    );
    await context.read<AppState>().update((d) {
      // Seit dem Öffnen kann jemand sie erledigt haben.
      final now = d.chore(chore.id);
      final open = d.openChore(chore.id);
      final number = now == null ? 0 : d.nextChoreNumber(now);
      d.put(_planned || now == null
          ? chore.at(number, _due)
          : open == null
              ? chore.at(now.turn, now.due)
              : chore.at(number, open.due));
    });
    return true;
  }

  Future<bool> _delete() async {
    if (!await confirmDelete(context,
        title: 'Aufgabe löschen?',
        text: '„${_old!.title}“ wird bei allen gelöscht. Schon gesammelte '
            'Punkte bleiben.')) {
      return false;
    }
    if (!mounted) return false;
    await context.read<AppState>().delete(_old);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final people = context.read<AppState>().data.people.where(
        (p) => !(p is Member && p.removed) || _people.contains(p.id));
    return EditorFrame(
      title: _old == null ? 'Neue Aufgabe' : 'Aufgabe',
      onSave: _save,
      onDelete: _old == null ? null : _delete,
      children: [
        TextField(
          controller: _title,
          autofocus: _old == null,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
              labelText: 'Aufgabe',
              hintText: 'z. B. Haus EG saugen',
              errorText: _titleError),
        ),
        TextField(
          controller: _points,
          keyboardType: TextInputType.number,
          inputFormatters: _pointsFormat,
          decoration: InputDecoration(
              labelText: 'Punkte',
              helperText: 'Gibt es für jedes Erledigen.',
              errorText: _pointsError),
        ),
        PickerField(
          label: _finished ? 'Erneut fällig' : 'Nächstes Mal fällig',
          icon: Icons.event_outlined,
          value: _finished && !_planned ? null : formatDayName(_due),
          onTap: _pickDue,
        ),
        Builder(
          builder: (field) => PickerField(
            label: 'Wiederholen',
            icon: Icons.repeat,
            value: _repeat?.label ?? 'Einmalig',
            onTap: () => _pickRepeat(field),
            onClear:
                _repeat == null ? null : () => setState(() => _repeat = null),
          ),
        ),
        if (_canCountFromDone)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ab dem Erledigen zählen'),
            subtitle: Text(_fromDone
                ? 'Wird sie später erledigt, verschiebt sich auch das nächste '
                    'Mal.'
                : 'Fester Takt, auch wenn sie später erledigt wird.'),
            value: _fromDone,
            onChanged: (v) => setState(() {
              _fromDone = v;
              // Der feste Takt beginnt mit dem Termin, der hier steht.
              if (!v) _repeat = _repeat?.startingAt(_due, before: _repeat);
              _fromDoneSet = true;
            }),
          ),
        const Text('Wer ist zuständig?'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilterChip(
              avatar: const Icon(Icons.pan_tool_outlined),
              label: const Text('Aufgaben-Pool'),
              showCheckmark: false,
              selected: _people.isEmpty,
              onSelected: (_) => setState(() => _people = {}),
            ),
            for (final p in people)
              FilterChip(
                avatar: PersonAvatar(p, radius: 12),
                label: Text(p.name),
                showCheckmark: false,
                selected: _people.contains(p.id),
                onSelected: (on) => setState(() =>
                    on ? _people.add(p.id) : _people.remove(p.id)),
              ),
          ],
        ),
        Text(
          _people.isEmpty
              ? 'Wer Zeit hat, übernimmt sie.'
              : _people.length == 1
                  ? 'Gehört fest dieser Person.'
                  : 'Eine der Personen erledigt sie und bekommt die Punkte.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        TextField(
          controller: _note,
          minLines: 2,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Notiz'),
        ),
      ],
    );
  }
}

class _LevelFields {
  _LevelFields(String name, String points)
      : name = TextEditingController(text: name),
        points = TextEditingController(text: points);

  final TextEditingController name;
  final TextEditingController points;

  void dispose() {
    name.dispose();
    points.dispose();
  }
}

/// Namen und Punkte aller Level ändern.
class LevelsEditor extends StatefulWidget {
  const LevelsEditor({super.key});

  @override
  State<LevelsEditor> createState() => _LevelsEditorState();
}

class _LevelsEditorState extends State<LevelsEditor> {
  late List<_LevelFields> _rows =
      _fields(context.read<AppState>().data.choreLevels);

  /// Entfernte Zeilen: Ihre Felder sind bis zum nächsten Aufbau noch da.
  final _gone = <_LevelFields>[];
  String? _error;

  static List<_LevelFields> _fields(List<ChoreLevel> levels) =>
      [for (final l in levels) _LevelFields(l.name, '${l.points}')];

  @override
  void dispose() {
    for (final r in [..._rows, ..._gone]) {
      r.dispose();
    }
    super.dispose();
  }

  Future<bool> _save() async {
    final levels = [
      for (final r in _rows)
        ChoreLevel(r.name.text.trim(), int.tryParse(r.points.text) ?? -1),
    ];
    final error = levels.any((l) => l.name.isEmpty)
        ? 'Jedes Level braucht einen Namen.'
        : levels.skip(1).any((l) => l.points < 1)
            ? 'Jedes Level nach dem ersten braucht mindestens 1 Punkt.'
            : levels.map((l) => l.points).toSet().length < levels.length
                ? 'Zwei Level haben dieselbe Punktzahl.'
                : null;
    setState(() => _error = error);
    if (error != null) return false;
    levels.sort((a, b) => a.points.compareTo(b.points));
    await context
        .read<AppState>()
        .put(ChoreLevels(sort: newSort(), levels: levels));
    return true;
  }

  @override
  Widget build(BuildContext context) => EditorFrame(
        title: 'Level',
        onSave: _save,
        footer: _error == null
            ? null
            : Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
        children: [
          const Text('Ein Level ist erreicht, sobald jemand so viele Punkte '
              'gesammelt hat. Das erste gilt von Anfang an.'),
          for (final (i, r) in _rows.indexed)
            Row(
              key: ObjectKey(r),
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: r.name,
                    maxLength: 40,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                        labelText: 'Level ${i + 1}', counterText: ''),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: r.points,
                    enabled: i > 0,
                    keyboardType: TextInputType.number,
                    inputFormatters: _pointsFormat,
                    decoration: const InputDecoration(labelText: 'Ab Punkten'),
                  ),
                ),
                SizedBox(
                  width: 48,
                  child: i == 0
                      ? null
                      : IconButton(
                          tooltip: 'Level ${i + 1} entfernen',
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(() {
                            _gone.add(r);
                            _rows.remove(r);
                          }),
                        ),
                ),
              ],
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('Level hinzufügen'),
                onPressed: () => setState(() => _rows.add(_LevelFields('', ''))),
              ),
              TextButton.icon(
                icon: const Icon(Icons.restart_alt),
                label: const Text('Vorgabe einsetzen'),
                onPressed: () => setState(() {
                  _gone.addAll(_rows);
                  _rows = _fields(ChoreLevels.standard);
                  _error = null;
                }),
              ),
            ],
          ),
        ],
      );
}
