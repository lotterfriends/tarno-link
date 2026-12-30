import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../icons.dart';
import '../models.dart';
import '../screens/diary_editors.dart';
import '../screens/diary_screen.dart';
import '../theme.dart';
import '../wall_time.dart';
import 'common.dart';

/// Wie lange der letzte Eintrag her ist. Zählt von selbst weiter, solange die
/// Seite offen ist.
class LastEntryText extends StatefulWidget {
  const LastEntryText(this.diary,
      {super.key, this.prefix = 'Letzter Eintrag ', this.none, this.style});

  final Diary diary;
  final String prefix;

  /// Text, wenn es keinen Eintrag gibt.
  final String? none;
  final TextStyle? style;

  @override
  State<LastEntryText> createState() => _LastEntryTextState();
}

class _LastEntryTextState extends State<LastEntryText> {
  late final Timer _timer =
      Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _timer;
  }

  /// Ein paar Minuten gehen die Uhren zweier Geräte auseinander.
  static DateTime _soon() => wallNow().add(const Duration(minutes: 5));

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final last = context
        .watch<AppState>()
        .data
        .lastDiaryEntry(widget.diary.id, _soon());
    return Text(
        last == null
            ? widget.none ?? 'Noch keine Einträge'
            : '${widget.prefix}${formatAgo(last.at, last.hasTime)}',
        style: widget.style);
  }
}

/// Karte eines Tagebuchs mit Knopf für einen neuen Eintrag.
class DiaryTile extends StatelessWidget {
  const DiaryTile(this.diary, {super.key});

  final Diary diary;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: rowGap),
        child: Card(
          child: ListTile(
            leading: ListIcon(diary.icon,
                color: Theme.of(context).colorScheme.primary),
            title: Text(diary.name),
            subtitle: LastEntryText(diary),
            contentPadding: const EdgeInsets.only(left: 16, right: 4),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (diary.audience != Audience.family)
                AudienceIcon(diary.audience),
              IconButton(
                tooltip: 'Neuer Eintrag in ${diary.name}',
                icon: const Icon(Icons.add),
                onPressed: () =>
                    showEditor(context, DiaryEntryEditor(diary: diary)),
              ),
            ]),
            onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                    builder: (_) => DiaryScreen(diaryId: diary.id))),
          ),
        ),
      );
}

/// Zeile für die Übersicht der Familie: „Bauchschmerzen: vor 3 Tagen“.
class DiaryLine extends StatelessWidget {
  const DiaryLine(this.diary, {super.key});

  final Diary diary;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(children: [
          ListIcon(diary.icon,
              size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 6),
          Expanded(
            child: LastEntryText(diary,
                prefix: '${diary.name}: ', none: '${diary.name}: kein Eintrag'),
          ),
          if (diary.audience != Audience.family)
            AudienceIcon(diary.audience, size: 16),
        ]),
      );
}
