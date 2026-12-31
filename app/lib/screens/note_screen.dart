import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../note_format.dart';
import '../note_pdf.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/note_text.dart';
import '../widgets/note_toolbar.dart';
import '../widgets/save_pdf.dart';

Future<void> openNote(BuildContext context, Note note, {String? personId}) =>
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => NoteScreen(noteId: note.id, personId: personId)));

/// Eine Notiz zum Lesen. Geändert wird sie erst über „Notiz bearbeiten“.
class NoteScreen extends StatefulWidget {
  const NoteScreen({super.key, required this.noteId, this.personId});

  final String noteId;

  /// Siehe [NoteEditor.personId].
  final String? personId;

  @override
  State<NoteScreen> createState() => _NoteScreenState();
}

class _NoteScreenState extends State<NoteScreen> {
  /// Ändert sich, wenn andere die Notiz sehen sollen.
  late String _id = widget.noteId;
  bool _exporting = false;

  Future<void> _edit(Note note) async {
    final state = context.read<AppState>();
    await showEditor(
        context,
        NoteEditor(
            note: note,
            personId: widget.personId,
            onSaved: (id) {
              if (mounted) setState(() => _id = id);
            }));
    // Beim Bearbeiten gelöscht.
    if (mounted && state.data.note(_id) == null) Navigator.pop(context);
  }

  Future<void> _export(Note note, String? about) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _exporting = true);
    String? message;
    try {
      final bytes = await notePdf(note, about: about, today: today());
      final saved = await savePdf([
        if (note.title.isEmpty) 'Notiz' else note.title,
        ?about,
        formatDay(today()),
      ], bytes);
      if (saved) message = 'PDF gespeichert. Es ist nicht verschlüsselt.';
    } catch (e) {
      debugPrint('PDF nicht gespeichert: $e');
      message = 'Das PDF konnte nicht gespeichert werden.';
    }
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
    if (mounted) setState(() => _exporting = false);
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final note = data.note(_id);
    if (note == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(
            child: EmptyHint(
                icon: Icons.delete_outline,
                text: 'Diese Notiz gibt es nicht mehr.')),
      );
    }
    final theme = Theme.of(context);
    final shared = note.audience == Audience.family;
    final about = note.personId == null
        ? (shared ? 'Familie' : null)
        : data.person(note.personId)?.name;
    return Scaffold(
      appBar: AppBar(
        actions: [
          if (!shared) AudienceIcon(note.audience),
          IconButton(
            tooltip: 'Als PDF exportieren',
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: _exporting ? null : () => _export(note, about),
          ),
          IconButton(
            tooltip: 'Notiz bearbeiten',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _edit(note),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Narrow(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
          children: [
            if (note.title.isNotEmpty)
              Semantics(
                header: true,
                child: SelectableText(note.title,
                    style: theme.textTheme.headlineMedium
                        ?.copyWith(color: theme.colorScheme.primary)),
              ),
            if (about != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(about,
                    style:
                        TextStyle(color: theme.colorScheme.onSurfaceVariant)),
              ),
            const SizedBox(height: 16),
            NoteText(note.text),
          ],
        ),
      ),
    );
  }
}

/// Notiz zu einer Person oder (ohne [personId]) der Familie anlegen oder ändern.
class NoteEditor extends StatefulWidget {
  const NoteEditor({super.key, this.note, this.personId, this.onSaved});

  final Note? note;
  final String? personId;

  /// Bekommt die ID der Notiz; sie ändert sich mit [Note.audience].
  final ValueChanged<String>? onSaved;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final _old = widget.note;
  late final _title = TextEditingController(text: _old?.title);
  late final _text = NoteController(text: _old?.text);
  final _textFocus = FocusNode();
  late Audience _audience = _old?.audience ?? Audience.family;

  String? _error;

  static const _maxLength = 10000;

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    final title = _title.text.trim();
    // Einrückung am Anfang gehört zur Liste.
    final text = _text.text.trimRight().replaceFirst(RegExp(r'^(\s*\n)+'), '');
    if (title.isEmpty && text.trim().isEmpty) {
      setState(() => _error = 'Bitte etwas eingeben');
      return false;
    }
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    if (!state.canUse(_audience)) {
      // Das Konto ist inzwischen ein Kinderkonto.
      setState(() => _audience = Audience.personal);
      messenger.showSnackBar(const SnackBar(
          content: Text('Notizen nur für Eltern kann dein Konto nicht mehr '
              'anlegen. Bitte wähle neu, wer die Notiz sieht.')));
      return false;
    }
    if (!await confirmAudience(context,
        from: _old?.audience, to: _audience,
        what: title.isEmpty ? 'diese Notiz' : '„$title“')) {
      return false;
    }
    final note = Note(
      id: _old?.id ?? newListId(_audience),
      sort: _old?.sort ?? newSort(),
      personId: widget.personId,
      title: title,
      text: text,
    );
    String? id;
    // In einem Schritt, siehe ListEditor.
    await state.update((d) {
      final now = d.note(_old?.id);
      if (_old != null && now == null) return;
      // Inzwischen kann sie verschoben sein.
      final saved = note.copyWith(sort: now?.sort);
      d.put(saved);
      id = d.setNoteAudience(saved, _audience);
    });
    if (id == null) {
      // Auf einem anderen Gerät gelöscht, oder andere sehen sie jetzt.
      messenger.showSnackBar(const SnackBar(
          content: Text('Diese Notiz gibt es so nicht mehr, die Änderung '
              'wurde nicht gespeichert.')));
      return false;
    }
    widget.onSaved?.call(id!);
    return true;
  }

  Future<bool> _delete() async {
    final state = context.read<AppState>();
    if (!await confirmDelete(context, title: 'Notiz löschen?')) return false;
    await state.delete(_old!);
    return true;
  }

  void _apply(TextEditingValue Function(TextEditingValue) change) {
    final value = change(_text.value);
    // So lang wie beim Tippen, siehe maxLength.
    if (value.text.characters.length > _maxLength &&
        value.text.length > _text.text.length) {
      return;
    }
    _textFocus.requestFocus();
    _text.value = value;
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return EditorFrame(
      title: _old == null ? 'Neue Notiz' : 'Notiz',
      onSave: _save,
      onDelete: _old == null ? null : _delete,
      footer: NoteToolbar(onChange: _apply),
      children: [
        TextField(
          controller: _title,
          autofocus: _old == null,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Titel'),
        ),
        if (AudiencePicker.offered(state, _old?.audience))
          AudiencePicker(
            title: 'Wer sieht die Notiz?',
            value: _audience,
            old: _old?.audience,
            onChanged: (a) => setState(() => _audience = a),
          ),
        CallbackShortcuts(
          bindings: noteShortcuts(_apply),
          child: TextField(
            controller: _text,
            focusNode: _textFocus,
            inputFormatters: const [
              NoteListFormatter(maxLength: _maxLength),
            ],
            minLines: 8,
            maxLines: null,
            // Verschlüsselt muss die Notiz in einen Datensatz passen (48 KB).
            maxLength: _maxLength,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
                labelText: 'Text', alignLabelWithHint: true, errorText: _error),
          ),
        ),
      ],
    );
  }
}
