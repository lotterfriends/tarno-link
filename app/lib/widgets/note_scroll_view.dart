import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import 'note_tile.dart';

/// Eine Seite, auf der zwischen [before] und [after] Notizen stehen. Lange
/// gedrückt lassen sie sich verschieben; am Rand rollt die ganze Seite mit.
class NoteScrollView extends StatefulWidget {
  const NoteScrollView({
    super.key,
    required this.padding,
    required this.notes,
    this.personId,
    required this.before,
    this.after = const [],
  });

  final EdgeInsets padding;
  final List<Note> notes;
  final String? personId;
  final List<Widget> before;
  final List<Widget> after;

  @override
  State<NoteScrollView> createState() => _NoteScrollViewState();
}

class _NoteScrollViewState extends State<NoteScrollView> {
  /// Reihenfolge, bis die neue gespeichert ist: Sonst spränge die Notiz nach
  /// dem Loslassen kurz zurück.
  List<Note>? _moved;

  List<Note> get _notes => _moved ?? widget.notes;

  Future<void> _move(int from, int to) async {
    final notes = [..._notes];
    if (from == to) return;
    final note = notes.removeAt(from);
    notes.insert(to, note);
    setState(() => _moved = notes);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<AppState>().update((d) =>
          d.moveNote(note.id, after: to == 0 ? null : notes[to - 1].id));
    } catch (e) {
      debugPrint('Notiz nicht verschoben: $e');
      messenger.showSnackBar(const SnackBar(
          content: Text('Das hat nicht geklappt. Ist der Speicher voll?')));
    }
    // Nur die eigene: Inzwischen kann schon die nächste verschoben sein.
    if (mounted && identical(_moved, notes)) setState(() => _moved = null);
  }

  @override
  Widget build(BuildContext context) {
    final notes = _notes;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: widget.padding,
          sliver: SliverMainAxisGroup(slivers: [
            SliverList.list(children: widget.before),
            SliverReorderableList(
              // Ändert ein anderes Gerät die Reihenfolge, während man zieht,
              // stimmen die Plätze nicht mehr: Neu anfangen bricht das ab,
              // sonst träfe es eine andere Notiz.
              key: ValueKey(notes.map((n) => n.id).join(' ')),
              itemCount: notes.length,
              itemBuilder: (_, i) => ReorderableDelayedDragStartListener(
                key: ValueKey(notes[i].id),
                index: i,
                enabled: notes.length > 1,
                child: NoteTile(notes[i], personId: widget.personId),
              ),
              onReorderStart: (_) => Feedback.forLongPress(context),
              onReorderItem: _move,
              proxyDecorator: (child, _, animation) => ScaleTransition(
                scale: Tween(begin: 1.0, end: 1.03).animate(animation),
                child: child,
              ),
            ),
            SliverList.list(children: widget.after),
          ]),
        ),
      ],
    );
  }
}
