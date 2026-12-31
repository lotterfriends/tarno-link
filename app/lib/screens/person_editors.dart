import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../models.dart';
import '../photo.dart';
import '../theme.dart';
import '../wall_time.dart';
import '../widgets/common.dart';

/// Kind anlegen oder [person] ändern. Konten entstehen und verschwinden unter
/// „Familienmitglieder“, hier geht es nur um Name, Bild, Geburtstag und
/// Farbe.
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
  late DateTime? _birthday = _old?.birthday;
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

  Future<void> _pickBirthday() async {
    final now = today();
    final old = _birthday;
    final day = await pickDay(
        context, old == null || old.isAfter(now) ? now : old,
        first: DateTime.utc(1900), last: now, yearFirst: old == null);
    if (day != null && mounted) setState(() => _birthday = day);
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
          .copyWith(
              name: name,
              color: _color,
              photo: () => _photo,
              birthday: () => _birthday)));
    } else {
      final id = _old?.id ?? newId();
      await state.update((d) {
        d.put(Child(
          id: id,
          sort: _old?.sort ?? newSort(),
          name: name,
          color: _color,
          photo: _photo,
          birthday: _birthday,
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
            'bei allen gelöscht. Termine mit anderen Personen und '
            'Einträge in anderen Listen bleiben.'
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
        id: '',
        sort: 0,
        name: _name.text.trim(),
        color: _color,
        photo: _photo,
        birthday: _birthday);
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
        PickerField(
          label: 'Geburtstag',
          icon: Icons.cake_outlined,
          value: _birthday == null ? null : formatBirthday(_birthday!),
          onTap: _pickBirthday,
          onClear: () => setState(() => _birthday = null),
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
