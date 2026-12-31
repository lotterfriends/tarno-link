import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../icons.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';

const ungroupedName = 'Ohne Kategorie';

/// Stellt die Liste [id] in [group] vor [before], sonst ans Ende. `false`, wenn
/// es nicht ging.
Future<bool> _moveList(AppState state, ScaffoldMessengerState messenger,
    String id, ListGroupKey group,
    {String? before}) async {
  final old = state.data.list(id);
  final changed = old != null && state.data.groupOf(old) != group;
  void failed(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  try {
    var ok = false;
    await state.update((d) => ok = d.moveList(id, group, before: before));
    if (!ok) {
      failed('Das ging nicht: Die Liste oder das Ziel wurde inzwischen '
          'gelöscht.');
      return false;
    }
    // In einer zugeklappten Gruppe wäre die Liste sonst nicht zu sehen.
    if (group.personId ?? group.categoryId case final id? when changed) {
      await state.setCollapsed(id, false);
    }
    return true;
  } catch (e) {
    debugPrint('Liste nicht verschoben: $e');
    failed('Das hat nicht geklappt. Ist der Speicher voll?');
    return false;
  }
}

/// Umgibt eine rollende Seite, auf der sich Listen lange gedrückt ziehen
/// lassen: Am Rand rollt sie mit. Wer loslässt, ohne zu ziehen, bekommt die
/// Auswahl von [showListMover].
class ListDragArea extends StatefulWidget {
  const ListDragArea({super.key, required this.builder});

  /// Ob gerade gezogen wird, sagt [dragging].
  final Widget Function(BuildContext context, bool dragging) builder;

  @override
  State<ListDragArea> createState() => _ListDragAreaState();
}

class _ListDragAreaState extends State<ListDragArea> {
  String? _list;
  EdgeDraggingAutoScroller? _scroller;
  int? _pointer;
  Offset _start = Offset.zero;
  Offset _at = Offset.zero;

  /// Gilt auch noch, wenn die Liste losgelassen ist.
  bool _moved = false;

  void _begin(BuildContext tile, String id) => setState(() {
        _list = id;
        _moved = false;
        _scroller = EdgeDraggingAutoScroller(Scrollable.of(tile),
            velocityScalar: 20, onScrollViewScrolled: _scroll);
      });

  // Hier statt an der gezogenen Liste: Rollt sie aus dem Bild, gibt es ihr
  // Widget nicht mehr, und das Rollen hörte nie auf.
  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _pointer || _list == null) return;
    if ((e.position - _start).distance > kTouchSlop) _moved = true;
    _at = e.position;
    if (_moved) _scroll();
  }

  /// Auch nach jedem Stück Weg erneut, damit es weiterrollt, wenn der Finger
  /// am Rand stillhält.
  void _scroll() {
    if (_list == null) return;
    _scroller!.startAutoScrollIfNecessary(
        Rect.fromCenter(center: _at, width: 1, height: 96));
  }

  void _end(PointerEvent e) {
    final id = _list;
    if (e.pointer != _pointer || id == null) return;
    _scroller?.stopAutoScroll();
    setState(() => _list = null);
    if (!_moved && e is PointerUpEvent) showListMover(context, id);
  }

  @override
  void dispose() {
    _scroller?.stopAutoScroll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (e) {
          if (_list != null) return;
          _pointer = e.pointer;
          _start = e.position;
        },
        onPointerMove: _onMove,
        onPointerUp: _end,
        onPointerCancel: _end,
        child: widget.builder(context, _list != null),
      );
}

/// Eine Liste der Übersicht zum Ziehen und als Ziel für andere: Sie landen
/// davor oder dahinter. Braucht [ListDragArea].
class DraggableList extends StatefulWidget {
  const DraggableList(
      {super.key,
      required this.list,
      required this.next,
      required this.sideways,
      required this.child});

  final PlannerList list;

  /// Die Liste dahinter in derselben Gruppe.
  final String? next;

  /// Stehen Listen nebeneinander?
  final bool sideways;
  final Widget child;

  @override
  State<DraggableList> createState() => _DraggableListState();
}

class _DraggableListState extends State<DraggableList> {
  /// Wo eine Liste darüber landen würde.
  bool? _after;

  bool? _side(DragTargetDetails<String> d) {
    if (d.data == widget.list.id) return null;
    final box = context.findRenderObject()! as RenderBox;
    final at = box.globalToLocal(d.offset);
    return widget.sideways
        ? at.dx > box.size.width / 2
        : at.dy > box.size.height / 2;
  }

  void _show(bool? after) {
    if (after != _after) setState(() => _after = after);
  }

  void _drop(DragTargetDetails<String> d) {
    final after = _side(d);
    _show(null);
    if (after == null) return;
    final state = context.read<AppState>();
    // Steht die gezogene schon dahinter, bleibt sie dort.
    _moveList(state, ScaffoldMessenger.of(context), d.data,
        state.data.groupOf(widget.list),
        before: after ? widget.next : widget.list.id);
  }

  @override
  Widget build(BuildContext context) {
    final line = BorderSide(
        color: Theme.of(context).colorScheme.primary, width: 3);
    final (start, end) = (
      _after == false ? line : BorderSide.none,
      _after == true ? line : BorderSide.none,
    );
    final area = context.findAncestorStateOfType<_ListDragAreaState>()!;
    return DragTarget<String>(
      onMove: (d) => _show(_side(d)),
      onLeave: (_) => _show(null),
      onAcceptWithDetails: _drop,
      builder: (_, _, _) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
            border: widget.sideways
                ? Border(left: start, right: end)
                : Border(top: start, bottom: end)),
        child: LongPressDraggable<String>(
          data: widget.list.id,
          maxSimultaneousDrags: 1,
          // So ist das Ziel, worauf der Finger zeigt.
          dragAnchorStrategy: pointerDragAnchorStrategy,
          onDragStarted: () => area._begin(context, widget.list.id),
          feedback: _Dragged(widget.list),
          childWhenDragging: Opacity(opacity: 0.4, child: widget.child),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Was unter dem Finger hängt.
class _Dragged extends StatelessWidget {
  const _Dragged(this.list);

  final PlannerList list;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FractionalTranslation(
      translation: const Offset(-0.15, -0.5),
      child: Material(
        elevation: 6,
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: cardRadius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              ListIcon(list.icon, color: theme.colorScheme.primary),
              const SizedBox(width: 16),
              Flexible(
                child: Text(list.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Eine ganze Gruppe als Ziel für Listen aus anderen: Sie landen am Ende, auch
/// wenn die Gruppe leer oder zugeklappt ist.
class ListGroupTarget extends StatelessWidget {
  const ListGroupTarget({super.key, required this.group, required this.child});

  final ListGroupKey group;
  final Widget child;

  @override
  Widget build(BuildContext context) => DragTarget<String>(
        onWillAcceptWithDetails: (d) {
          final data = context.read<AppState>().data;
          final list = data.list(d.data);
          return list != null && data.groupOf(list) != group;
        },
        onAcceptWithDetails: (d) => _moveList(context.read<AppState>(),
            ScaffoldMessenger.of(context), d.data, group),
        builder: (context, over, _) => DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: cardRadius,
            color: over.isEmpty
                ? null
                : Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.16),
          ),
          child: child,
        ),
      );
}

/// Verschieben ohne Ziehen: Platz in der Gruppe ändern oder eine andere wählen.
Future<void> showListMover(BuildContext context, String listId) {
  final messenger = ScaffoldMessenger.of(context);
  return showDialog<void>(
    context: context,
    builder: (dialog) {
      final state = dialog.watch<AppState>();
      final data = state.data;
      final list = data.list(listId);
      if (list == null) {
        return const AlertDialog(
            content: Text('Diese Liste wurde inzwischen gelöscht.'));
      }
      final now = data.groupOf(list);
      final others = data.listsIn(now);
      final at = others.indexWhere((l) => l.id == listId);

      Widget target(String name, Widget icon, ListGroupKey group) => ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: SizedBox(width: 24, child: Center(child: icon)),
            title: Text(name),
            selected: group == now,
            trailing: group == now ? const Icon(Icons.check) : null,
            onTap: () async {
              Navigator.pop(dialog);
              if (group == now) return;
              if (await _moveList(state, messenger, listId, group)) {
                messenger
                  ..hideCurrentSnackBar()
                  ..showSnackBar(SnackBar(
                      content:
                          Text('„${list.name}“ nach „$name“ verschoben')));
              }
            },
          );

      Widget arrow(String tooltip, IconData icon, bool on, int before) =>
          IconButton(
            tooltip: tooltip,
            icon: Icon(icon),
            onPressed: on
                ? () => _moveList(state, messenger, listId, now,
                    before: others.elementAtOrNull(before)?.id)
                : null,
          );

      return SimpleDialog(
        title: Text('„${list.name}“ verschieben'),
        children: [
          if (others.length > 1)
            ListTile(
              contentPadding: const EdgeInsets.only(left: 24, right: 12),
              title: Text('Platz ${at + 1} von ${others.length}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                arrow('Nach oben', Icons.arrow_upward, at > 0, at - 1),
                arrow('Nach unten', Icons.arrow_downward,
                    at < others.length - 1, at + 2),
              ]),
            ),
          target(ungroupedName, const Icon(Icons.checklist), ungrouped),
          for (final c in data.categories)
            target(c.name, ListIcon(c.icon),
                (personId: null, categoryId: c.id)),
          for (final p in data.people)
            target(p.name, PersonAvatar(p, radius: 12),
                (personId: p.id, categoryId: null)),
        ],
      );
    },
  );
}
