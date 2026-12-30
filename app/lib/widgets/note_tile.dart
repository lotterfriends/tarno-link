import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../note_format.dart';
import '../screens/note_screen.dart';
import '../theme.dart';
import 'common.dart';

/// Eine Notiz, zum Lesen antippen.
class NoteTile extends StatelessWidget {
  const NoteTile(this.note, {super.key, this.personId, this.text, this.trailing});

  final Note note;
  final String? personId;

  /// Statt des Anfangs der Notiz.
  final String? text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final text = this.text ?? plainNote(note.text).trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: rowGap),
      child: Card(
        child: ListTile(
          title: note.title.isEmpty ? null : Text(note.title),
          subtitle: text.isEmpty
              ? null
              : Text(text, maxLines: 4, overflow: TextOverflow.ellipsis),
          trailing: note.audience == Audience.family
              ? trailing
              : Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
                  AudienceIcon(note.audience),
                  ?trailing,
                ]),
          onTap: () => openNote(context, note, personId: personId),
        ),
      ),
    );
  }
}
