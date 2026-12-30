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
  bool _exporting = false;

  Note? _find(AppData data) =>
      data.notes.where((n) => n.id == widget.noteId).firstOrNull;

  Future<void> _edit(Note note) async {
    final state = context.read<AppState>();
    await showEditor(
        context, NoteEditor(note: note, personId: widget.personId));
    // Beim Bearbeiten gelöscht.
    if (mounted && _find(state.data) == null) Navigator.pop(context);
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
    final note = _find(data);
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
    final about = note.personId == null
        ? 'Familie'
        : data.person(note.personId)?.name;
    return Scaffold(
      appBar: AppBar(
        actions: [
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
  const NoteEditor({super.key, this.note, this.personId});

  final Note? note;
  final String? personId;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final _old = widget.note;
  late final _title = TextEditingController(text: _old?.title);
  late final _text = NoteController(text: _old?.text);
  final _textFocus = FocusNode();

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
  Widget build(BuildContext context) => EditorFrame(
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
