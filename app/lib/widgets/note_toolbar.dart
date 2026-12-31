import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../note_format.dart';
import 'note_text.dart';

/// Zeigt die Formatierung schon beim Schreiben, die Formatzeichen blass.
class NoteController extends TextEditingController {
  NoteController({super.text});

  @override
  TextSpan buildTextSpan(
      {required BuildContext context,
      TextStyle? style,
      required bool withComposing}) {
    final scheme = Theme.of(context).colorScheme;
    final faint = TextStyle(color: scheme.outline);
    final composing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;
    final spans = <TextSpan>[];
    var at = 0;

    /// Was die Tastatur gerade ergänzt, ist unterstrichen.
    void add(String text, TextStyle? look) {
      final start = at;
      at += text.length;
      final a = composing.isValid ? composing.start.clamp(start, at) : at;
      final b = composing.isValid ? composing.end.clamp(a, at) : at;
      for (final (from, to, active) in [
        (start, a, false),
        (a, b, true),
        (b, at, false),
      ]) {
        if (from == to) continue;
        spans.add(TextSpan(
          text: text.substring(from - start, to - start),
          style: active
              ? (look ?? const TextStyle()).copyWith(
                  decoration: TextDecoration.combine([
                    ?look?.decoration,
                    TextDecoration.underline,
                  ]))
              : look,
        ));
      }
    }

    for (final source in noteSource(text)) {
      if (source.start > 0) add('\n', null);
      for (final (:start, :line) in source.parts) {
        // Striche zwischen den Zellen einer Tabelle.
        add(text.substring(at, start), faint);
        add(line.prefix,
            line.isList ? TextStyle(color: scheme.primary) : faint);
        for (final s in line.source) {
          var look = noteSpanStyle(scheme, s);
          if (line.type == NoteLineType.heading) {
            look = look.copyWith(
                fontWeight: FontWeight.bold,
                fontSize: line.level == 1 ? 20 : 18);
          } else if (source.row == NoteRow.header) {
            look = look.copyWith(fontWeight: FontWeight.bold);
          }
          add(s.text, s.marker ? look.merge(faint) : look);
        }
      }
      add(text.substring(at, source.end), faint);
    }
    return TextSpan(style: style, children: spans);
  }
}

typedef NoteChange = TextEditingValue Function(TextEditingValue value);

Map<ShortcutActivator, VoidCallback> noteShortcuts(
        void Function(NoteChange) apply) =>
    {
      for (final (key, style) in [
        (LogicalKeyboardKey.keyB, NoteStyle.bold),
        (LogicalKeyboardKey.keyI, NoteStyle.italic),
      ]) ...{
        SingleActivator(key, control: true): () =>
            apply((v) => toggleStyle(v, style)),
        SingleActivator(key, meta: true): () =>
            apply((v) => toggleStyle(v, style)),
      },
    };

/// Knöpfe zum Formatieren.
class NoteToolbar extends StatelessWidget {
  const NoteToolbar({super.key, required this.onChange});

  final void Function(NoteChange change) onChange;

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
        child: Material(
          color: Theme.of(context).colorScheme.surfaceContainer,
          child: SafeArea(
            top: false,
            child: SizedBox(
              width: double.infinity,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    for (final (icon, label, change) in <(
                      IconData,
                      String,
                      NoteChange
                    )>[
                      (
                        Icons.format_bold,
                        'Fett',
                        (v) => toggleStyle(v, NoteStyle.bold)
                      ),
                      (
                        Icons.format_italic,
                        'Kursiv',
                        (v) => toggleStyle(v, NoteStyle.italic)
                      ),
                      (
                        Icons.format_strikethrough,
                        'Durchgestrichen',
                        (v) => toggleStyle(v, NoteStyle.strike)
                      ),
                      (
                        Icons.title,
                        'Überschrift',
                        (v) => toggleLines(v, NoteLineType.heading)
                      ),
                      (
                        Icons.format_list_bulleted,
                        'Aufzählung',
                        (v) => toggleLines(v, NoteLineType.bullet)
                      ),
                      (
                        Icons.format_list_numbered,
                        'Nummerierung',
                        (v) => toggleLines(v, NoteLineType.number)
                      ),
                    ])
                      IconButton(
                        tooltip: label,
                        icon: Icon(icon),
                        onPressed: () => onChange(change),
                      ),
                    PopupMenuButton<int>(
                      tooltip: 'Tabelle',
                      icon: const Icon(Icons.table_chart_outlined),
                      iconColor: Theme.of(context).colorScheme.onSurfaceVariant,
                      onSelected: (n) => onChange((v) => insertTable(v, n)),
                      itemBuilder: (_) => [
                        for (var n = 2; n <= 6; n++)
                          PopupMenuItem(value: n, child: Text('$n Spalten')),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
