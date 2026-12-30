import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../photo.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Kind anlegen oder [person] ändern. Konten entstehen und verschwinden unter
/// „Familienmitglieder“, hier geht es nur um Name, Bild und Farbe.
class PersonEditor extends StatefulWidget {
  const PersonEditor({super.key, this.person});

  final Person? person;

  @override
  State<PersonEditor> createState() => _PersonEditorState();
}

class _PersonEditorState extends State<PersonEditor> {
  late final _old = widget.person;
  late final _name = TextEditingController(text: _old?.name);
  late int _color = _old == null
      ? _freeColor()
      : personColorIndex(context.read<AppState>().data, _old);
  late String? _photo = _old?.photo;
  late final _accountBefore =
      context.read<AppState>().data.accountsOf(_old?.id ?? '').firstOrNull?.id;
  late String? _account = _accountBefore;
  bool _loading = false;
  String? _error;
  String? _photoError;

  /// Erste Farbe, die noch niemand hat.
  int _freeColor() {
    final data = context.read<AppState>().data;
    final used = {for (final p in data.people) personColorIndex(data, p)};
    for (var i = 0; i < personColors.length; i++) {
      if (!used.contains(i)) return i;
    }
    return used.length % personColors.length;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    if (_loading) return;
    setState(() => _photoError = null);
    String? photo;
    try {
      final file = await FilePicker.pickFile(type: FileType.image);
      if (file == null || !mounted) return;
      setState(() => _loading = true);
      photo = await preparePhoto(await file.readAsBytes());
    } catch (e) {
      debugPrint('Bild nicht lesbar: $e');
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (photo == null) {
        _photoError = 'Das Bild konnte nicht gelesen werden. '
            'Bitte ein JPEG oder PNG wählen.';
      } else {
        _photo = photo;
      }
    });
  }

  Future<bool> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Bitte einen Namen eingeben');
      return false;
    }
    final state = context.read<AppState>();
    if (_old case final Member old) {
      // Rolle und Verknüpfung können sich inzwischen geändert haben.
      await state.update((d) => d.put((d.member(old.id) ?? old)
          .copyWith(name: name, color: _color, photo: () => _photo)));
    } else {
      final id = _old?.id ?? newId();
      await state.update((d) {
        d.put(Child(
          id: id,
          sort: _old?.sort ?? newSort(),
          name: name,
          color: _color,
          photo: _photo,
        ));
        if (_account != _accountBefore) {
          d.relink(id, from: _accountBefore, to: _account);
        }
      });
    }
    return true;
  }

  Future<bool> _delete() async {
    final state = context.read<AppState>();
    if (!await confirmDelete(context,
        title: '${_old!.name} löschen?',
        text: 'Auch die Listen, Notizen, Tagebücher und Termine von '
            '${_old.name} werden '
            'bei allen gelöscht. Termine mit anderen Personen bleiben.'
            '${state.data.accountsOf(_old.id).isEmpty ? '' : ' Das Konto bleibt bestehen.'}')) {
      return false;
    }
    await state.delete(_old);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = state.data;
    // Kinderkonten, die noch frei sind oder schon zu diesem Kind gehören.
    final accounts = [
      if (_old is! Member && state.sync.account != null)
        for (final m in data.members)
          // Das gewählte bleibt in der Auswahl, auch wenn es sich
          // inzwischen ändert.
          if (m.id == _account ||
              m.id == _accountBefore ||
              data.canLink(m, _old?.id))
            m,
    ];
    final preview = Child(
        id: '', sort: 0, name: _name.text.trim(), color: _color, photo: _photo);
    return EditorFrame(
      title: switch (_old) {
        null => 'Neues Kind',
        Child() => 'Kind',
        Member(isParent: true) => 'Elternteil',
        Member(removed: true) => 'Person',
        Member() => 'Kind',
      },
      onSave: _save,
      onDelete: _old is Child ? _delete : null,
      children: [
        Center(
          child: _loading
              ? const SizedBox(
                  width: 112,
                  height: 112,
                  child: Center(child: CircularProgressIndicator()))
              : PersonAvatar(preview, radius: 56),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.photo_outlined),
              label: Text(_photo == null ? 'Bild wählen' : 'Bild ändern'),
              onPressed: _loading ? null : _pickPhoto,
            ),
            if (_photo != null)
              TextButton(
                  onPressed: () => setState(() => _photo = null),
                  child: const Text('Bild entfernen')),
          ],
        ),
        if (_photoError != null)
          Text(_photoError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        TextField(
          controller: _name,
          autofocus: _old == null,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: 'Name', errorText: _error),
          onChanged: (_) => setState(() {}),
        ),
        if (_old is! Member && state.sync.account != null)
          accounts.isEmpty
              ? Text(
                  'Noch kein Konto. Lade es unter „Familienmitglieder“ mit der '
                  'Rolle Kind ein, danach lässt es sich hier verknüpfen.',
                  style: Theme.of(context).textTheme.bodySmall)
              : PersonDropdown(
                  label: 'Verknüpftes Konto',
                  none: 'Kein Konto',
                  helper: 'Mit Konto gibt es nur einen Eintrag für beide. Was '
                      'dem Konto zugeordnet war, steht dann beim Kind.',
                  people: accounts,
                  value: _account,
                  onChanged: (v) => _account = v,
                ),
        const Text('Farbe im Kalender'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (i, c) in personColors.indexed)
              ChoiceChip(
                showCheckmark: false,
                avatar: CircleAvatar(backgroundColor: paletteColor(context, i)),
                label: Text(c.$1),
                selected: _color == i,
                onSelected: (_) => setState(() => _color = i),
              ),
          ],
        ),
      ],
    );
  }
}

/// Notiz zu einer Person oder (ohne [personId]) der Familie anlegen oder ändern.
class NoteEditor extends StatefulWidget {
  const NoteEditor({super.key, this.note, this.personId});

  final Note? note;
  final String? personId;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final _old = widget.note;
  late final _title = TextEditingController(text: _old?.title);
  late final _text = TextEditingController(text: _old?.text);
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    final title = _title.text.trim();
    final text = _text.text.trim();
    if (title.isEmpty && text.isEmpty) {
      setState(() => _error = 'Bitte etwas eingeben');
      return false;
    }
    await context.read<AppState>().put(Note(
          id: _old?.id ?? newId(),
          sort: _old?.sort ?? newSort(),
          personId: widget.personId,
          title: title,
          text: text,
        ));
    return true;
  }

  Future<bool> _delete() async {
    final state = context.read<AppState>();
    if (!await confirmDelete(context, title: 'Notiz löschen?')) return false;
    await state.delete(_old!);
    return true;
  }

  @override
  Widget build(BuildContext context) => EditorFrame(
        title: _old == null ? 'Neue Notiz' : 'Notiz',
        onSave: _save,
        onDelete: _old == null ? null : _delete,
        children: [
          TextField(
            controller: _title,
            autofocus: _old == null,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Titel'),
          ),
          TextField(
            controller: _text,
            minLines: 8,
            maxLines: null,
            // Verschlüsselt muss die Notiz in einen Datensatz passen (48 KB).
            maxLength: 10000,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
                labelText: 'Text', alignLabelWithHint: true, errorText: _error),
          ),
        ],
      );
}
