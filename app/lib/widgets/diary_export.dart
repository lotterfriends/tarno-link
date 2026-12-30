import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../diary_pdf.dart';
import '../models.dart';
import '../wall_time.dart';

/// Zeiträume für den Export, in Tagen einschließlich heute; `null` = alles.
const _periods = <(int?, String)>[
  (null, 'Alle Einträge'),
  (30, 'Letzte 30 Tage'),
  (90, 'Letzte 90 Tage'),
  (365, 'Letzte 365 Tage'),
];

/// Fragt nach dem Zeitraum und speichert das Tagebuch als PDF.
class DiaryExportDialog extends StatefulWidget {
  const DiaryExportDialog(this.diary, {super.key});

  final Diary diary;

  @override
  State<DiaryExportDialog> createState() => _DiaryExportDialogState();
}

class _DiaryExportDialogState extends State<DiaryExportDialog> {
  int? _days;
  bool _busy = false;
  String? _error;

  List<DiaryEntry> _entries(AppData data) {
    final from = _days == null ? null : addDays(today(), 1 - _days!);
    return [
      for (final e in data.diaryEntriesOf(widget.diary.id))
        if (from == null || !e.at.isBefore(from)) e,
    ];
  }

  Future<void> _export() async {
    final data = context.read<AppState>().data;
    final messenger = ScaffoldMessenger.of(context);
    final diary = widget.diary;
    final person = data.person(diary.personId)?.name;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await diaryPdf(diary, _entries(data),
          person: person,
          period: _periods.firstWhere((p) => p.$1 == _days).$2,
          today: today());
      final name = [diary.name, ?person, formatDay(today())]
          .join(' ')
          // In Dateinamen nicht überall erlaubt.
          .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '-');
      final saved = await FilePicker.saveFile(
          fileName: '$name.pdf', bytes: bytes, mimeType: 'application/pdf');
      if (!mounted) return;
      // Der Browser lädt es ohne Rückmeldung herunter.
      if (saved == null && !kIsWeb) {
        // Speichern abgebrochen.
        setState(() => _busy = false);
        return;
      }
      Navigator.pop(context);
      messenger.showSnackBar(const SnackBar(content: Text('PDF gespeichert')));
    } catch (e) {
      debugPrint('PDF nicht gespeichert: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Das PDF konnte nicht gespeichert werden.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = _entries(context.watch<AppState>().data).length;
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Als PDF exportieren'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (days, label) in _periods)
                ChoiceChip(
                  showCheckmark: false,
                  label: Text(label),
                  selected: _days == days,
                  onSelected: (_) => setState(() => _days = days),
                ),
            ],
          ),
          Text(switch (count) {
            0 => 'Keine Einträge in diesem Zeitraum',
            1 => '1 Eintrag',
            _ => '$count Einträge',
          }),
          Text('Das PDF ist nicht verschlüsselt. Wer die Datei hat, kann sie '
              'lesen.', style: theme.textTheme.bodySmall),
          if (_error case final error?)
            Text(error, style: TextStyle(color: theme.colorScheme.error)),
        ],
      ),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Abbrechen')),
        FilledButton(
            onPressed: _busy || count == 0 ? null : _export,
            child: Text(_busy ? 'Moment …' : 'Speichern')),
      ],
    );
  }
}
