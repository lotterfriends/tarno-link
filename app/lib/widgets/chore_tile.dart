import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../chores.dart';
import '../format.dart';
import '../models.dart';
import '../permissions.dart';
import '../screens/chore_editors.dart';
import '../theme.dart';
import '../wall_time.dart';
import 'common.dart';
import 'reappear.dart';

/// Wer hier angemeldet ist; `null` ohne Konto.
Person? _me(AppState state) => state.data.person(state.sync.account?.id);

Future<Person?> _askWho(
        BuildContext context, String title, List<Person> people) =>
    showDialog<Person>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(title),
        children: [
          for (final p in people)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, p),
              child: Row(children: [
                PersonAvatar(p, radius: 16),
                const SizedBox(width: 16),
                Expanded(child: Text(p.name)),
              ]),
            ),
        ],
      ),
    );

/// Hakt [entry] ab. Die Punkte bekommt, wer dafür zuständig ist, bei Aufgaben
/// aus dem Pool das eigene Konto. Ist das nicht eindeutig oder [ask] gesetzt,
/// kommt vorher die Frage danach.
Future<void> _finish(BuildContext context, ChoreEntry entry,
    {bool ask = false}) async {
  final state = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  if (!state.data.canFinish(entry, today())) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
          content: Text('Das ist heute schon erledigt. Das nächste Mal lässt '
              'sich ab morgen abhaken.')));
    return;
  }
  final people = entry.people(state.data);
  final choices = ask || people.isEmpty ? state.data.people : people;
  final me = _me(state);
  Person? who;
  if (!ask && people.length == 1) {
    who = people.single;
  } else if (!ask && me != null && choices.any((p) => p.id == me.id)) {
    who = me;
  } else if (choices.isNotEmpty) {
    who = await _askWho(context, 'Wer hat es erledigt?', choices);
    if (who == null) return;
  }
  final before = state.data.choreScore(who?.id)?.number;
  var done = false;
  // Nicht erst nach dem Speichern: Safari erlaubt Ton nur direkt beim Antippen.
  state.pling();
  await state.update((d) {
    done = d.finishChore(entry.chore.id, entry.number, who?.id,
        at: DateTime.now());
    if (done) {
      state.markFollowed(ChoreTurn.idOf(entry.chore.id, entry.number + 1));
    }
  });
  final after = state.data.choreScore(who?.id);
  final up = before != null && after != null && after.number > before;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(!done
        ? const SnackBar(content: Text('Das ist schon erledigt.'))
        : SnackBar(
            content: Text(who == null
                ? '„${entry.title}“ erledigt'
                : '${formatPoints(entry.points)} für ${who.name}'
                    '${up ? '. Neues Level: ${after.level.name}!' : ''}'),
            persist: false,
            action: SnackBarAction(
                label: 'Rückgängig',
                onPressed: () => state.update(
                    (d) => d.reopenChore(entry.chore.id, entry.number))),
          ));
}

/// Darf das angemeldete Konto zurücknehmen, was [doneBy] erledigt hat?
bool canReopen(AppState state, String? doneBy) =>
    state.can(Permission.manageChores) ||
    doneBy != null && state.data.person(doneBy)?.id == _me(state)?.id;

/// Nimmt nach einer Rückfrage zurück, dass [t] erledigt ist.
Future<void> confirmReopen(BuildContext context, ChoreTurn t) async {
  final state = context.read<AppState>();
  if (await confirm(context,
      title: 'Zurücknehmen?',
      text: '„${t.title}“ vom ${formatDateShort(t.due)} gilt dann als nicht '
          'erledigt, und ${formatPoints(t.points)} fallen weg.',
      action: 'Zurücknehmen')) {
    await state.update((d) => d.reopenChore(t.choreId, t.number));
  }
}

enum _Action { finishAs, release, edit }

/// Eine Haushaltsaufgabe zum Abhaken und Übernehmen.
class ChoreTile extends StatelessWidget {
  const ChoreTile(this.entry,
      {super.key, this.showDay = true, this.inCalendar = false});

  final ChoreEntry entry;

  /// Die Fälligkeit mit anzeigen.
  final bool showDay;

  /// Zwischen Terminen: mit Farbstreifen und dem Namen des Moduls.
  final bool inCalendar;

  Future<void> _claim(BuildContext context) async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final who = _me(state) ??
        await _askWho(context, 'Wer übernimmt das?', state.data.people);
    if (who == null) return;
    final id = who.id;
    var ok = false;
    await state.update(
        (d) => ok = d.claimChore(entry.chore.id, entry.number, id));
    if (ok) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
          const SnackBar(content: Text('Das hat schon jemand übernommen.')));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = state.data;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chore = entry.chore;
    final people = entry.people(data);
    final manage = state.can(Permission.manageChores);
    final me = _me(state);
    final overdue = entry.overdueOn(today());
    final muted =
        theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    return Reappear(
      id: ChoreTurn.idOf(chore.id, entry.number),
      child: Padding(
        padding: const EdgeInsets.only(bottom: rowGap),
        child: Card(
          child: InkWell(
            onTap: manage
                ? () => showEditor(context, ChoreEditor(chore: chore))
                : null,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (inCalendar)
                    Container(
                        width: 5,
                        color: people.isEmpty
                            ? scheme.primary
                            : personColor(context, data, people.first)),
                  if (entry.done && !canReopen(state, entry.turn!.doneBy))
                    const PointMark(done: true)
                  else
                    DoneCheckbox(
                      label: '${entry.title} erledigt',
                      value: entry.done,
                      onChanged: (v) => v
                          ? _finish(context, entry)
                          : confirmReopen(context, entry.turn!),
                    ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(entry.title,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                  decoration: entry.done
                                      ? TextDecoration.lineThrough
                                      : null)),
                          Text.rich(
                            TextSpan(children: [
                              if (showDay)
                                TextSpan(
                                    text: '${formatDayName(entry.due)} · ',
                                    style: overdue
                                        ? TextStyle(color: scheme.error)
                                        : null),
                              TextSpan(
                                  text: [
                                if (inCalendar) AppModule.chores.label,
                                formatPoints(entry.points),
                                ?chore.repeat?.label,
                              ].join(' · ')),
                            ]),
                            style: muted,
                          ),
                          if (chore.note.isNotEmpty && !inCalendar)
                            Text(chore.note,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: muted),
                        ],
                      ),
                    ),
                  ),
                  if (entry.isFree(data) && data.people.isNotEmpty)
                    Center(
                      // Bei großer Schrift bleibt sonst kein Platz für den Titel.
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 140),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: TextButton(
                            onPressed: () => _claim(context),
                            child: const Text('Übernehmen'),
                          ),
                        ),
                      ),
                    ),
                  for (final p in people)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Center(
                          child: Tooltip(
                              message: p.name,
                              child: PersonAvatar(p, radius: 14))),
                    ),
                  if (entry.done)
                    const SizedBox(width: 12)
                  else
                    Center(
                      child: PopupMenuButton<_Action>(
                        tooltip: 'Mehr zu ${entry.title}',
                        onSelected: (a) => switch (a) {
                          _Action.finishAs => _finish(context, entry, ask: true),
                          _Action.release => state.update((d) =>
                              d.releaseChore(chore.id, entry.number)),
                          _Action.edit =>
                            showEditor(context, ChoreEditor(chore: chore)),
                        },
                        itemBuilder: (_) => [
                          if (data.people.isNotEmpty)
                            const PopupMenuItem(
                                value: _Action.finishAs,
                                child: Text('Erledigt von …')),
                          if (entry.isClaimed(data) &&
                              (manage || people.single.id == me?.id))
                            const PopupMenuItem(
                                value: _Action.release,
                                child: Text('Zurück in den Pool')),
                          if (manage)
                            const PopupMenuItem(
                                value: _Action.edit, child: Text('Bearbeiten')),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
