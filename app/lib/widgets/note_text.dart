import 'dart:math' as math;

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

    for (final block in parseNote(widget.text)) {
      final NoteLine line;
      switch (block) {
        case NoteTable():
          flush();
          children.add(_NoteTableView(block, _spans));
          continue;
        case NoteLine():
          line = block;
      }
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

/// Tabelle, die sich seitlich schieben lässt, wenn sie nicht in die Breite
/// passt.
class _NoteTableView extends StatefulWidget {
  const _NoteTableView(this.table, this.spans);

  final NoteTable table;
  final List<InlineSpan> Function(NoteLine cell) spans;

  @override
  State<_NoteTableView> createState() => _NoteTableViewState();
}

class _NoteTableViewState extends State<_NoteTableView> {
  final _scroll = ScrollController();
  final _table = GlobalKey();
  late final _selection = _TableDelegate(_table);

  @override
  void dispose() {
    _scroll.dispose();
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final table = widget.table;
    final body = theme.textTheme.bodyLarge;
    final head = body?.copyWith(fontWeight: FontWeight.bold);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: LayoutBuilder(
        builder: (context, box) => Scrollbar(
          controller: _scroll,
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            // Platz für den Balken.
            padding: const EdgeInsets.only(bottom: 8),
            child: _TableFrame(
              width: box.maxWidth,
              child: SelectionContainer(
                delegate: _selection,
                child: Table(
                  key: _table,
                  defaultColumnWidth: const _ColumnWidth(),
                  border: TableBorder.all(
                      color: theme.colorScheme.outlineVariant,
                      borderRadius: BorderRadius.circular(8)),
                  children: [
                    for (final (i, row) in table.rows.indexed)
                      TableRow(children: [
                        for (final (n, cell) in row.indexed)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            child: Text.rich(
                              TextSpan(children: widget.spans(cell)),
                              style: i == 0 ? head : body,
                              textAlign: switch (table.columns[n]) {
                                NoteAlign.left => TextAlign.left,
                                NoteAlign.center => TextAlign.center,
                                NoteAlign.right => TextAlign.right,
                              },
                            ),
                          ),
                      ]),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Breite nach dem Inhalt. Längere Texte brechen um, dabei bleiben Wörter
/// möglichst ganz.
class _ColumnWidth extends IntrinsicColumnWidth {
  const _ColumnWidth();

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) {
    final word = super.minIntrinsicWidth(cells, containerWidth);
    final all = super.maxIntrinsicWidth(cells, containerWidth);
    return math.max(math.min(word, 240), math.min(all, 120));
  }
}

/// Gibt der Tabelle [width], oder mehr, wenn ihre Spalten das brauchen.
class _TableFrame extends SingleChildRenderObjectWidget {
  const _TableFrame({required this.width, super.child});

  final double width;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTableFrame(width);

  @override
  void updateRenderObject(
          BuildContext context, _RenderTableFrame renderObject) =>
      renderObject.width = width;
}

class _RenderTableFrame extends RenderProxyBox {
  _RenderTableFrame(this._width);

  double _width;
  set width(double value) {
    if (value == _width) return;
    _width = value;
    markNeedsLayout();
  }

  BoxConstraints _inner() => BoxConstraints(
      maxWidth:
          math.max(_width, child!.getMinIntrinsicWidth(double.infinity)));

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(child!.getDryLayout(_inner()));

  @override
  void performLayout() {
    child!.layout(_inner(), parentUsesSize: true);
    size = constraints.constrain(child!.size);
  }
}

/// Kopiert Zellen mit Tabulatoren dazwischen, wie es Tabellenprogramme
/// erwarten. Leere Zellen zählen mit, obwohl sich in ihnen nichts auswählen
/// lässt.
class _TableDelegate extends StaticSelectionContainerDelegate {
  _TableDelegate(this.table);

  final GlobalKey table;

  @override
  SelectedContent? getSelectedContent() {
    final box = table.currentContext?.findRenderObject();
    if (box is! RenderTable) return super.getSelectedContent();
    final found = <({int row, int column, String text})>[];
    for (final s in selectables) {
      final text = s.getSelectedContent()?.plainText;
      if (text == null) continue;
      final at = MatrixUtils.transformPoint(s.getTransformTo(box), Offset.zero);
      var row = 0;
      while (row + 1 < box.rows && box.getRowBox(row + 1).top <= at.dy) {
        row++;
      }
      final column = box.row(row).toList().lastIndexWhere(
          (c) => (c.parentData! as TableCellParentData).offset.dx <= at.dx);
      found.add((row: row, column: math.max(column, 0), text: text));
    }
    if (found.isEmpty) return null;
    final out = StringBuffer();
    // Über mehrere Zeilen bleiben die Spalten untereinander.
    var (row, column) = found.first.row == found.last.row
        ? (found.first.row, found.first.column)
        : (found.first.row, 0);
    for (final cell in found) {
      while (row < cell.row) {
        out
          ..write('\t' * (box.columns - 1 - column))
          ..write('\n');
        row++;
        column = 0;
      }
      out
        ..write('\t' * math.max(0, cell.column - column))
        ..write(cell.text);
      column = cell.column;
    }
    return SelectedContent(plainText: out.toString());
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
