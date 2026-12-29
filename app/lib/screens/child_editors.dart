import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../photo.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Kind anlegen oder ändern.
class ChildEditor extends StatefulWidget {
  const ChildEditor({super.key, this.kid});

  final Child? kid;

  @override
  State<ChildEditor> createState() => _ChildEditorState();
}

class _ChildEditorState extends State<ChildEditor> {
  late final _old = widget.kid;
  late final _name = TextEditingController(text: _old?.name);
  late int _color = _old?.color ?? _freeColor();
  late String? _photo = _old?.photo;
  bool _loading = false;
  String? _error;
  String? _photoError;

  /// Erste Farbe, die noch kein Kind hat.
  int _freeColor() {
    final used =
        context.read<AppState>().data.children.map((c) => c.color).toSet();
    for (var i = 0; i < childColors.length; i++) {
      if (!used.contains(i)) return i;
    }
    return used.length % childColors.length;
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
    await context.read<AppState>().put(Child(
          id: _old?.id ?? newId(),
          sort: _old?.sort ?? newSort(),
          name: name,
          color: _color,
          photo: _photo,
        ));
    return true;
  }

  Future<bool> _delete() async {
    final state = context.read<AppState>();
    if (!await confirmDelete(context,
        title: '${_old!.name} löschen?',
        text: 'Auch die Listen, Notizen und Termine von ${_old.name} werden '
            'bei allen gelöscht. Termine mit mehreren Kindern bleiben.')) {
      return false;
    }
    await state.delete(_old);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final preview = Child(
        id: '', sort: 0, name: _name.text.trim(), color: _color, photo: _photo);
    return EditorFrame(
      title: _old == null ? 'Neues Kind' : 'Kind',
      onSave: _save,
      onDelete: _old == null ? null : _delete,
      children: [
        Center(
          child: _loading
              ? const SizedBox(
                  width: 112,
                  height: 112,
                  child: Center(child: CircularProgressIndicator()))
              : ChildAvatar(preview, radius: 56),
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
        const Text('Farbe im Kalender'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (i, c) in childColors.indexed)
              ChoiceChip(
                showCheckmark: false,
                avatar: CircleAvatar(backgroundColor: childColor(context, i)),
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

/// Notiz zu einem Kind anlegen oder ändern.
class NoteEditor extends StatefulWidget {
  const NoteEditor({super.key, this.note, required this.childId});

  final Note? note;
  final String childId;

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
          childId: widget.childId,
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
