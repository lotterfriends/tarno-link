import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../chores.dart';
import '../format.dart';
import '../models.dart';
import '../permissions.dart';
import '../theme.dart';
import '../wall_time.dart';
import '../widgets/chore_tile.dart';
import '../widgets/common.dart';
import 'chore_editors.dart';
import 'search_screen.dart';

enum _Page { chores, points }

/// Haushaltsaufgaben und Punktestand der Familie.
class ChoresScreen extends StatefulWidget {
  const ChoresScreen({super.key});

  @override
  State<ChoresScreen> createState() => _ChoresScreenState();
}

class _ChoresScreenState extends State<ChoresScreen> {
  var _page = _Page.chores;

  /// Nur Aufgaben dieser Person bzw. nur die aus dem Pool.
  String? _personId;
  bool _pool = false;

  static const _fewDone = 10;
  static const _manyDone = 200;
  bool _allDone = false;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = state.data;
    final manage = state.can(Permission.manageChores);
    return Scaffold(
      appBar: AppBar(
        title: Text(AppModule.chores.label),
        actions: const [SearchButton(), SizedBox(width: 8)],
      ),
      floatingActionButton: !manage || _page != _Page.chores
          ? null
          : AddButton(
              tooltip: 'Neue Aufgabe',
              onPressed: () => showEditor(context, const ChoreEditor()),
            ),
      body: Narrow(
        child: ListView(
          // Beim Wechsel wieder oben anfangen.
          key: ValueKey(_page),
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
          children: [
            SegmentedButton<_Page>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: _Page.chores, label: Text('Aufgaben')),
                ButtonSegment(value: _Page.points, label: Text('Punkte')),
              ],
              selected: {_page},
              onSelectionChanged: (v) => setState(() => _page = v.single),
            ),
            const SizedBox(height: 8),
            ...switch (_page) {
              _Page.chores => _chores(data, manage),
              _Page.points => _points(state, manage),
            },
          ],
        ),
      ),
    );
  }

  List<Widget> _chores(AppData data, bool manage) {
    final people = data.people;
    // Wer gefiltert ist, kann inzwischen gelöscht sein.
    if (_personId != null && !people.any((p) => p.id == _personId)) {
      _personId = null;
    }
    final all = data.openChores;
    final open = all
        .where((c) => _pool
            ? c.isFree(data)
            : _personId == null ||
                c.people(data).any((p) => p.id == _personId))
        .toList();
    final finished = data.finishedChores;
    final now = today();
    void filter({String? personId, bool pool = false}) => setState(() {
          _personId = personId;
          _pool = pool;
        });
    return [
      if (people.isNotEmpty)
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final (label, avatar, selected, onTap) in [
                (
                  'Alle',
                  null,
                  !_pool && _personId == null,
                  () => filter()
                ),
                (
                  'Aufgaben-Pool',
                  const Icon(Icons.pan_tool_outlined),
                  _pool,
                  () => filter(pool: true)
                ),
                for (final p in people)
                  (
                    p.name,
                    PersonAvatar(p, radius: 12),
                    _personId == p.id,
                    () => filter(personId: p.id)
                  ),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: avatar,
                    showCheckmark: false,
                    label: Text(label),
                    selected: selected,
                    onSelected: (_) => onTap(),
                  ),
                ),
            ],
          ),
        ),
      if (open.isEmpty)
        EmptyHint(
          icon: Icons.cleaning_services_outlined,
          text: all.isNotEmpty || finished.isNotEmpty
              ? 'Hier steht gerade nichts an.'
              : manage
                  ? 'Leg Aufgaben an, die regelmäßig anfallen, zum Beispiel '
                      '„Haus EG saugen“ alle 5 Tage. Verteil sie fest oder leg '
                      'sie in den Pool, aus dem sich jeder etwas nehmen kann.'
                  : 'Noch keine Aufgaben.',
        ),
      for (final (title, group) in [
        ('Überfällig', open.where((c) => c.due.isBefore(now))),
        ('Heute', open.where((c) => c.due == now)),
        ('Demnächst', open.where((c) => c.due.isAfter(now))),
      ])
        if (group.isNotEmpty) ...[
          SectionTitle(title),
          for (final c in group)
            ChoreTile(c, key: ValueKey(c.chore.id), showDay: c.due != now),
        ],
      if (manage && finished.isNotEmpty && !_pool && _personId == null) ...[
        const SectionTitle('Einmalige, schon erledigt'),
        for (final c in finished)
          Padding(
            padding: const EdgeInsets.only(bottom: rowGap),
            child: Card(
              child: ListTile(
                leading: const Icon(Icons.check_circle_outline),
                title: Text(c.title),
                subtitle: const Text('Zum erneuten Einplanen antippen'),
                onTap: () => showEditor(context, ChoreEditor(chore: c)),
              ),
            ),
          ),
      ],
    ];
  }

  List<Widget> _points(AppState state, bool manage) {
    final data = state.data;
    final scheme = Theme.of(context).colorScheme;
    final scores = data.choreScores;
    final history = data.choreHistory.take(_manyDone).toList();
    return [
      if (scores.isEmpty)
        const EmptyHint(
          icon: Icons.emoji_events_outlined,
          text: 'Punkte sammeln Personen aus dem Reiter „Familie“. Leg dort '
              'zuerst jemanden an.',
        ),
      for (final s in scores)
        Padding(
          padding: const EdgeInsets.only(bottom: rowGap),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  PersonAvatar(s.person, radius: 28),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.person.name,
                            style: Theme.of(context).textTheme.titleLarge),
                        Text('Level ${s.number}: ${s.level.name} · '
                            '${formatPoints(s.points)}'),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: s.progress,
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(4),
                          color: personColor(context, data, s.person),
                          semanticsLabel: 'Fortschritt von ${s.person.name}',
                        ),
                        const SizedBox(height: 4),
                        Text(
                          s.next == null
                              ? 'Höchstes Level erreicht'
                              : 'Noch ${formatPoints(s.next!.points - s.points)} '
                                  'bis ${s.next!.name}',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      SectionTitle('Level',
          trailing: !manage
              ? null
              : IconButton(
                  tooltip: 'Level bearbeiten',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => showEditor(context, const LevelsEditor()),
                )),
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            spacing: 8,
            children: [
              for (final (i, l) in data.choreLevels.indexed)
                Row(children: [
                  Expanded(child: Text('${i + 1}. ${l.name}')),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                        l.points == 1
                            ? 'ab 1 Punkt'
                            : 'ab ${formatNumber(l.points)} Punkten',
                        textAlign: TextAlign.end,
                        style: TextStyle(color: scheme.onSurfaceVariant)),
                  ),
                ]),
            ],
          ),
        ),
      ),
      if (history.isNotEmpty) ...[
        const SectionTitle('Zuletzt erledigt'),
        for (final t in _allDone ? history : history.take(_fewDone))
          Padding(
            key: ValueKey(t.id),
            padding: const EdgeInsets.only(bottom: rowGap),
            child: _done(state, t),
          ),
        if (history.length > _fewDone)
          TextButton(
            onPressed: () => setState(() => _allDone = !_allDone),
            child: Text(_allDone ? 'Weniger anzeigen' : 'Mehr anzeigen'),
          ),
      ],
    ];
  }

  Widget _done(AppState state, ChoreTurn t) {
    final person = state.data.person(t.doneBy);
    final when = formatDue(
        toWall(DateTime.fromMillisecondsSinceEpoch(t.doneAt!)), true);
    return Card(
      child: ListTile(
        leading: person == null
            ? const Icon(Icons.check_circle_outline)
            : PersonAvatar(person, radius: 16),
        title: Text(t.title),
        subtitle: Text([
          ?person?.name,
          when,
          formatPoints(t.points),
        ].join(' · ')),
        trailing: !canReopen(state, t.doneBy)
            ? null
            : IconButton(
                tooltip: 'Zurücknehmen',
                icon: const Icon(Icons.undo),
                onPressed: () async {
                  if (!await confirm(context,
                      title: 'Zurücknehmen?',
                      text: '„${t.title}“ gilt dann als nicht erledigt, und '
                          '${formatPoints(t.points)} fallen weg.',
                      action: 'Zurücknehmen')) {
                    return;
                  }
                  await state.update((d) => d.reopenChore(t.choreId, t.number));
                },
              ),
      ),
    );
  }
}
