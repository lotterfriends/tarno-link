import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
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

/// Wo eine gezogene Liste landen würde: in [group] vor der Liste [before], ohne
/// sie am Ende. [list] und [after] sagen, an welcher Zeile das zu sehen ist.
typedef _Spot = ({
  ListGroupKey group,
  String? before,
  String? list,
  bool after,
});

/// Umgibt eine rollende Seite, auf der sich Listen lange gedrückt ziehen
/// lassen: Am Rand rollt sie mit. Wer loslässt, ohne zu ziehen, bekommt die
/// Auswahl von [showListMover].
///
/// Sucht das Ziel selbst statt mit [DragTarget]: Das merkt nicht, wenn die
/// Seite unter dem ruhenden Finger weiterrollt.
class ListDragArea extends StatefulWidget {
  const ListDragArea({super.key, required this.builder});

  /// Ob gerade gezogen wird, sagt [dragging].
  final Widget Function(BuildContext context, bool dragging) builder;

  @override
  State<ListDragArea> createState() => _ListDragAreaState();
}

class _ListDragAreaState extends State<ListDragArea> {
  final _spot = ValueNotifier<_Spot?>(null);
  String? _list;
  EdgeDraggingAutoScroller? _scroller;
  int? _pointer;
  Offset _start = Offset.zero;
  Offset _at = Offset.zero;
  bool _moved = false;

  void _begin(BuildContext tile, String id, PointerDownEvent down) {
    if (_list != null) return;
    setState(() {
      _list = id;
      _pointer = down.pointer;
      _start = _at = down.position;
      _moved = false;
      _scroller = EdgeDraggingAutoScroller(Scrollable.of(tile),
          velocityScalar: 20, onScrollViewScrolled: _onScrolled);
    });
  }

  // Hier statt an der gezogenen Liste: Rollt sie aus dem Bild, gibt es ihr
  // Widget nicht mehr, und das Rollen hörte nie auf.
  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _pointer || _list == null) return;
    if ((e.position - _start).distance > kTouchSlop) _moved = true;
    _at = e.position;
    if (!_moved) return;
    _spot.value = _find();
    _scroll();
  }

  void _scroll() => _scroller!.startAutoScrollIfNecessary(
      Rect.fromCenter(center: _at, width: 1, height: 96));

  /// Nach jedem Stück Weg erneut, damit es weiterrollt, wenn der Finger am
  /// Rand stillhält. Das Ziel darunter steht erst fest, wenn neu gezeichnet ist.
  void _onScrolled() {
    if (_list == null) return;
    _scroll();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _list != null) _spot.value = _find();
    });
  }

  _Spot? _find() {
    final data = context.read<AppState>().data;
    final dragged = data.list(_list);
    if (dragged == null) return null;
    final hits = HitTestResult();
    WidgetsBinding.instance
        .hitTestInView(hits, _at, View.of(context).viewId);
    for (final hit in hits.path) {
      if (hit.target case RenderMetaData(:final metaData, :final size)) {
        if (metaData is DraggableList) {
          final list = metaData.list;
          if (list.id == dragged.id) return null;
          final at = (hit as BoxHitTestEntry).localPosition;
          final after = metaData.sideways
              ? at.dx > size.width / 2
              : at.dy > size.height / 2;
          return (
            group: data.groupOf(list),
            before: after ? metaData.next : list.id,
            list: list.id,
            after: after,
          );
        }
        if (metaData is ListGroupTarget) {
          final group = metaData.group;
          return data.groupOf(dragged) == group
              ? null
              : (group: group, before: null, list: null, after: true);
        }
      }
    }
    return null;
  }

  void _end(PointerEvent e) {
    final id = _list;
    if (e.pointer != _pointer || id == null) return;
    _scroller?.stopAutoScroll();
    // Neu gesucht: Bis eben kann die Seite noch gerollt sein.
    final spot = _moved && e is PointerUpEvent ? _find() : null;
    _spot.value = null;
    setState(() => _list = null);
    if (e is! PointerUpEvent) return;
    if (!_moved) {
      showListMover(context, id);
    } else if (spot != null) {
      _moveList(context.read<AppState>(), ScaffoldMessenger.of(context), id,
          spot.group,
          before: spot.before);
    }
  }

  @override
  void dispose() {
    _scroller?.stopAutoScroll();
    _spot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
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
  /// Finger auf dieser Liste. Der erste zieht.
  final _down = <PointerDownEvent>[];

  void _up(PointerEvent e) => _down.removeWhere((d) => d.pointer == e.pointer);

  @override
  Widget build(BuildContext context) {
    final line = BorderSide(
        color: Theme.of(context).colorScheme.primary, width: 3);
    final area = context.findAncestorStateOfType<_ListDragAreaState>()!;
    return MetaData(
      metaData: widget,
      behavior: HitTestBehavior.opaque,
      child: Listener(
        onPointerDown: _down.add,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: ValueListenableBuilder(
          valueListenable: area._spot,
          builder: (_, spot, child) {
            final here = spot != null && spot.list == widget.list.id;
            final start = here && !spot.after ? line : BorderSide.none;
            final end = here && spot.after ? line : BorderSide.none;
            return DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                  border: widget.sideways
                      ? Border(left: start, right: end)
                      : Border(top: start, bottom: end)),
              child: child,
            );
          },
          child: LongPressDraggable<String>(
            data: widget.list.id,
            maxSimultaneousDrags: 1,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            onDragStarted: () =>
                area._begin(context, widget.list.id, _down.first),
            feedback: _Dragged(widget.list),
            childWhenDragging: Opacity(opacity: 0.4, child: widget.child),
            child: widget.child,
          ),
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
  Widget build(BuildContext context) {
    final area = context.findAncestorStateOfType<_ListDragAreaState>()!;
    return MetaData(
      metaData: this,
      behavior: HitTestBehavior.opaque,
      child: ValueListenableBuilder(
        valueListenable: area._spot,
        builder: (context, spot, child) => DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: cardRadius,
            color: spot != null && spot.list == null && spot.group == group
                ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.16)
                : null,
          ),
          child: child,
        ),
        child: child,
      ),
    );
  }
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
