import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../icons.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/diary_export.dart';
import '../widgets/diary_tile.dart';
import 'diary_editors.dart';

/// Ein Tagebuch mit seinen Einträgen, der neueste zuerst.
class DiaryScreen extends StatefulWidget {
  const DiaryScreen({super.key, required this.diaryId});

  final String diaryId;

  @override
  State<DiaryScreen> createState() => _DiaryScreenState();
}

class _DiaryScreenState extends State<DiaryScreen> {
  late String _id = widget.diaryId;

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final diary = data.diary(_id);
    if (diary == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(
            child: EmptyHint(
                icon: Icons.auto_stories_outlined,
                text: 'Dieses Tagebuch gibt es nicht mehr.')),
      );
    }
    final entries = data.diaryEntriesOf(_id);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          ListIcon(diary.icon, color: scheme.primary),
          const SizedBox(width: 12),
          Flexible(child: Text(diary.name, overflow: TextOverflow.ellipsis)),
        ]),
        actions: [
          if (diary.audience != Audience.family) AudienceIcon(diary.audience),
          if (entries.isNotEmpty)
            IconButton(
              tooltip: 'Als PDF exportieren',
              icon: const Icon(Icons.picture_as_pdf_outlined),
              onPressed: () => showDialog<void>(
                  context: context, builder: (_) => DiaryExportDialog(diary)),
            ),
          IconButton(
            tooltip: 'Tagebuch bearbeiten',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => showEditor(
                context,
                DiaryEditor(
                    diary: diary,
                    personId: diary.personId,
                    onSaved: (id) {
                      if (mounted) setState(() => _id = id);
                    })),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: AddButton(
        tooltip: 'Neuer Eintrag',
        onPressed: () => showEditor(context, DiaryEntryEditor(diary: diary)),
      ),
      body: Narrow(
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 96),
          itemCount: entries.isEmpty ? 2 : entries.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (data.person(diary.personId) case final person?)
                      Text(person.name),
                    if (entries.isNotEmpty)
                      LastEntryText(diary,
                          style: TextStyle(color: scheme.onSurfaceVariant)),
                  ],
                ),
              );
            }
            if (entries.isEmpty) {
              return const EmptyHint(
                icon: Icons.auto_stories_outlined,
                text: 'Noch keine Einträge. Eigene Felder, etwa für Stärke '
                    'oder Dauer, legst du über den Stift an.',
              );
            }
            return _EntryCard(diary, entries[i - 1]);
          },
        ),
      ),
    );
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard(this.diary, this.entry);

  final Diary diary;
  final DiaryEntry entry;

  @override
  Widget build(BuildContext context) {
    final values = [
      for (final f in diary.fields)
        if (entry.values[f.id] case final v?) (f.name, formatFieldValue(v)),
    ];
    final muted =
        TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.only(bottom: rowGap),
      child: Card(
        child: ListTile(
          title: Text(formatDue(entry.at, entry.hasTime)),
          subtitle: values.isEmpty && entry.note.isEmpty
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (name, value) in values)
                      Text.rich(TextSpan(children: [
                        TextSpan(text: '$name: ', style: muted),
                        TextSpan(
                            text: value,
                            style: TextStyle(
                                color:
                                    Theme.of(context).colorScheme.onSurface)),
                      ])),
                    if (entry.note.isNotEmpty) Text(entry.note),
                  ],
                ),
          onTap: () => showEditor(
              context, DiaryEntryEditor(diary: diary, entry: entry)),
        ),
      ),
    );
  }
}
