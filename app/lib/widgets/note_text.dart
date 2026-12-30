import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../note_format.dart';
import 'item_links.dart';

/// Aussehen von [span], ergänzend zum umgebenden Text.
TextStyle noteSpanStyle(ColorScheme scheme, NoteSpan span) => TextStyle(
      fontWeight: span.styles.contains(NoteStyle.bold) ? FontWeight.bold : null,
      fontStyle:
          span.styles.contains(NoteStyle.italic) ? FontStyle.italic : null,
      color: span.link == null ? null : scheme.primary,
      decoration: TextDecoration.combine([
        if (span.styles.contains(NoteStyle.strike)) TextDecoration.lineThrough,
        if (span.link != null) TextDecoration.underline,
      ]),
      decorationColor: span.link == null ? null : scheme.primary,
    );

/// Formatierter Text einer Notiz zum Lesen, mit Links zum Antippen.
class NoteText extends StatefulWidget {
  const NoteText(this.text, {super.key});

  final String text;

  @override
  State<NoteText> createState() => _NoteTextState();
}

class _NoteTextState extends State<NoteText> {
  final _links = <String, TapGestureRecognizer>{};
  final _selection = _LinesDelegate();

  @override
  void dispose() {
    for (final l in _links.values) {
      l.dispose();
    }
    _selection.dispose();
    super.dispose();
  }

  List<InlineSpan> _spans(NoteLine line) {
    final scheme = Theme.of(context).colorScheme;
    return [
      for (final s in line.spans)
        TextSpan(
          text: s.text,
          style: noteSpanStyle(scheme, s),
          recognizer: s.link == null
              ? null
              : _links[s.link!] ??= (TapGestureRecognizer()
                ..onTap = () => openLink(context, s.link!)),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final body = theme.bodyLarge;
    final children = <Widget>[];
    // Einfache Zeilen hintereinander bilden einen Text.
    var plain = <NoteLine>[];
    void flush() {
      if (plain.isEmpty) return;
      children.add(Text.rich(
          TextSpan(children: [
            for (final (i, l) in plain.indexed) ...[
              if (i > 0) const TextSpan(text: '\n'),
              ..._spans(l),
            ],
          ]),
          style: body));
      plain = [];
    }

    for (final line in parseNote(widget.text)) {
      if (line.type == NoteLineType.text) {
        plain.add(line);
        continue;
      }
      flush();
      if (line.type == NoteLineType.heading) {
        children.add(Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 4),
          child: Semantics(
            header: true,
            child: Text.rich(TextSpan(children: _spans(line)),
                style: (line.level == 1 ? theme.titleLarge : theme.titleMedium)
                    ?.copyWith(fontWeight: FontWeight.bold)),
          ),
        ));
      } else {
        children.add(Padding(
          padding: EdgeInsets.only(left: 4 + 20.0 * line.level, bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                    minWidth: line.type == NoteLineType.bullet ? 20 : 28),
                child: Text(line.mark, style: body),
              ),
              Expanded(
                  child: Text.rich(TextSpan(children: _spans(line)),
                      style: body)),
            ],
          ),
        ));
      }
    }
    flush();
    return SelectionArea(
      child: SelectionContainer(
        delegate: _selection,
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    );
  }
}

/// Kopiert mehrere Zeilen mit ihren Umbrüchen; sonst hingen sie aneinander.
class _LinesDelegate extends StaticSelectionContainerDelegate {
  static final _mark = RegExp(r'^(•|\d{1,3}[.)])$');

  @override
  SelectedContent? getSelectedContent() {
    final out = StringBuffer();
    String? before;
    for (final s in selectables) {
      final text = s.getSelectedContent()?.plainText;
      if (text == null) continue;
      if (before != null) out.write(_mark.hasMatch(before) ? ' ' : '\n');
      out.write(text);
      before = text;
    }
    return before == null ? null : SelectedContent(plainText: out.toString());
  }
}
