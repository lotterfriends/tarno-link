import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../calendar.dart';
import '../format.dart';
import '../item_repeat.dart';
import '../models.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/repeat_picker.dart';

/// Schnellauswahl für die Dauer eines Termins, in Minuten.
const _durations = [15, 20, 30, 60];

/// Termin anlegen oder ändern. Bei Wiederholungen gilt die Änderung für alle;
/// löschen lässt sich auch nur das gewählte Vorkommen ([occurrence]).
class EventEditor extends StatefulWidget {
  const EventEditor(
      {super.key,
      this.event,
      this.occurrence,
      this.day,
      this.personId});

  final CalendarEvent? event;
  final CalendarEntry? occurrence;

  /// Vorgabe für neue Termine.
  final DateTime? day;
  final String? personId;

  @override
  State<EventEditor> createState() => _EventEditorState();
}

class _EventEditorState extends State<EventEditor> {
  late final _old = widget.event;
  late final _title = TextEditingController(text: _old?.title);
  late final _location = TextEditingController(text: _old?.location);
  late final _note = TextEditingController(text: _old?.note);
  late bool _allDay = _old?.allDay ?? false;
  late DateTime _start = _old?.start ?? _defaultStart();
  late DateTime _end = _old?.end ?? _start.add(const Duration(hours: 1));
  late ItemRepeat? _repeat = _old?.repeat;
  late DateTime? _until = _old?.repeatUntil;
  late Set<String> _people = _old == null
      ? {?widget.personId}
      : {
          for (final id in [..._old.childIds, ..._old.parentIds])
            context.read<AppState>().data.person(id)?.id ?? id,
        };
  String? _titleError;

  /// Nächste volle Stunde am gewünschten Tag.
  DateTime _defaultStart() {
    final hour = (DateTime.now().hour + 1).clamp(0, 22);
    return (widget.day ?? today()).add(Duration(hours: hour));
  }

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Verschiebt den Beginn und behält die Dauer.
  void _setStart(DateTime t) => setState(() {
        final length = _end.difference(_start);
        _start = t;
        _end = t.add(length);
        if (_until != null && _until!.isBefore(dayOf(t))) _until = null;
      });

  void _setEnd(DateTime t) => setState(() {
        _end = t.isBefore(_start) ? _start : t;
      });

  Future<void> _pickDate({required bool start}) async {
    final old = start ? _start : _end;
    final day =
        await pickDay(context, old, first: start ? null : dayOf(_start));
    if (day == null) return;
    final t = day.add(Duration(hours: old.hour, minutes: old.minute));
    start ? _setStart(t) : _setEnd(t);
  }

  Future<void> _pickTime({required bool start}) async {
    final old = start ? _start : _end;
    final t = await showTimePicker(
        context: context, initialTime: TimeOfDay.fromDateTime(old));
    if (t == null) return;
    var next = dayOf(old).add(Duration(hours: t.hour, minutes: t.minute));
    // „22 bis 1 Uhr“: Das Ende liegt am nächsten Tag.
    if (!start && next.isBefore(_start) && dayOf(old) == dayOf(_start)) {
      next = addDays(next, 1);
    }
    start ? _setStart(next) : _setEnd(next);
  }

  Future<void> _pickRepeat(BuildContext field) async {
    final r = await pickRepeat(field, current: _repeat, start: _start);
    if (r == null) return;
    _repeat = r.forEvent;
    // Der Termin beginnt am ersten gewählten Wochentag.
    _setStart(r.firstFrom(_start));
  }

  Future<bool> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = 'Bitte einen Titel eingeben');
      return false;
    }
    final state = context.read<AppState>();
    final start = _allDay ? dayOf(_start) : _start;
    final sameSeries = _old != null &&
        _old.repeat?.label == _repeat?.label &&
        dayOf(_old.start) == dayOf(start);
    await state.put(CalendarEvent(
      id: _old?.id ?? newId(),
      sort: _old?.sort ?? newSort(),
      title: title,
      start: start,
      end: _allDay ? dayOf(_end) : _end,
      allDay: _allDay,
      childIds: [
        for (final c in state.data.children)
          if (_people.contains(c.id)) c.id,
      ],
      parentIds: [
        for (final m in state.data.members)
          if (_people.contains(m.id)) m.id,
      ],
      location: _location.text.trim(),
      note: _note.text.trim(),
      repeat: _repeat,
      repeatUntil: _repeat == null ? null : _until,
      skip: sameSeries ? _old.skip : const [],
      by: _old == null ? state.sync.account?.id : _old.by,
    ));
    return true;
  }

  Future<bool> _delete() async {
    final state = context.read<AppState>();
    final old = _old!;
    final day = widget.occurrence?.firstDay;
    if (old.repeat == null || day == null) {
      if (!await confirmDelete(context, title: 'Termin löschen?',
          text: '„${old.title}“ wird bei allen gelöscht.')) {
        return false;
      }
      await state.delete(old);
      return true;
    }
    final all = await showDialog<bool>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Termin löschen?'),
        children: [
          SimpleDialogOption(
              onPressed: () => Navigator.pop(c, false),
              child: Text('Nur am ${formatDateShort(day)}')),
          SimpleDialogOption(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Alle Wiederholungen')),
          SimpleDialogOption(
              onPressed: () => Navigator.pop(c),
              child: const Text('Abbrechen')),
        ],
      ),
    );
    if (all == null) return false;
    if (all) {
      await state.delete(old);
    } else {
      await state.update((d) {
        final e = d.event(old.id);
        if (e != null) {
          d.put(e.copyWith(skip: {...e.skip, formatDay(day)}.toList()..sort()));
        }
      });
    }
    return true;
  }

  Widget _when({required bool start}) {
    final t = start ? _start : _end;
    final label = start ? 'Beginn' : 'Ende';
    return Row(
      children: [
        Expanded(
          flex: 3,
          child: PickerField(
              label: label,
              value: formatDateShort(t),
              onTap: () => _pickDate(start: start)),
        ),
        if (!_allDay) ...[
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: PickerField(
                label: 'Uhrzeit',
                value: formatTime(t),
                onTap: () => _pickTime(start: start)),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = context.read<AppState>().data;
    // Wer schon eingetragen ist, bleibt wählbar, auch ohne Konto.
    final people = {
      ...data.people,
      for (final id in _old?.parentIds ?? const <String>[]) ?data.person(id),
    }.toList();
    return EditorFrame(
      title: _old == null ? 'Neuer Termin' : 'Termin',
      onSave: _save,
      onDelete: _old == null ? null : _delete,
      children: [
        TextField(
          controller: _title,
          autofocus: _old == null,
          textCapitalization: TextCapitalization.sentences,
          decoration:
              InputDecoration(labelText: 'Titel', errorText: _titleError),
        ),
        if (people.isNotEmpty)
          PeoplePicker(
            people: people,
            selected: _people,
            onChanged: (v) => setState(() => _people = v),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Ganztägig'),
          value: _allDay,
          onChanged: (v) => setState(() {
            _allDay = v;
            // Aus einem ganztägigen Termin wird einer mit Uhrzeit.
            if (!v && _start == dayOf(_start)) {
              _start = _start.add(const Duration(hours: 9));
              _end = _end.add(const Duration(hours: 10));
            }
          }),
        ),
        _when(start: true),
        if (!_allDay) ...[
          const Text('Dauer'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final d in _durations.map((m) => Duration(minutes: m)))
                ChoiceChip(
                  showCheckmark: false,
                  label: Text('${d.inMinutes} Min.'),
                  selected: _end.difference(_start) == d,
                  onSelected: (_) => _setEnd(_start.add(d)),
                ),
            ],
          ),
        ],
        _when(start: false),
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
        if (_repeat != null)
          PickerField(
            label: 'Wiederholen bis',
            value: _until == null ? null : formatDateShort(_until!),
            onTap: () async {
              final d = await pickDay(context, _until ?? addDays(_start, 30),
                  first: dayOf(_start));
              if (d != null) setState(() => _until = d);
            },
            onClear: () => setState(() => _until = null),
          ),
        TextField(
          controller: _location,
          decoration: const InputDecoration(labelText: 'Ort'),
        ),
        TextField(
          controller: _note,
          minLines: 2,
          maxLines: 6,
          decoration: const InputDecoration(labelText: 'Notiz'),
        ),
      ],
    );
  }
}
