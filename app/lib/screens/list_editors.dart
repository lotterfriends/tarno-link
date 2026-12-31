import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../icons.dart';
import '../item_images.dart';
import '../item_repeat.dart';
import '../item_step.dart';
import '../models.dart';
import '../sync/sync_service.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/item_images.dart';
import '../widgets/item_links.dart';
import '../widgets/item_steps.dart';
import '../widgets/move_items.dart';
import 'page_images_screen.dart';
import '../widgets/repeat_picker.dart';

/// Liste anlegen oder ändern.
class ListEditor extends StatefulWidget {
  const ListEditor(
      {super.key,
      this.list,
      this.categoryId,
      this.personId,
      this.forTasks = false,
      this.onSaved});

  final PlannerList? list;

  /// Bekommt die ID der gespeicherten Liste. Sie ändert sich, wenn sich
  /// ändert, wer die Liste sieht.
  final ValueChanged<String>? onSaved;

  /// Vorgaben für neue Listen.
  final String? categoryId;
  final String? personId;

  /// Sie soll gleich Aufgaben aufnehmen, eine Merkliste passt also nicht.
  final bool forTasks;

  @override
  State<ListEditor> createState() => _ListEditorState();
}

class _ListEditorState extends State<ListEditor> {
  late final _old = widget.list;
  late final _name = TextEditingController(text: _old?.name);
  late String _icon = _old?.icon ?? 'list';
  late String? _category = _old == null ? widget.categoryId : _old.categoryId;
  late String? _person = _old == null ? widget.personId : _old.personId;
  late bool _offers = _old?.offers ?? false;
  late bool _showImages = _old?.showImages ?? false;
  late bool _memo = _old?.memo ?? false;
  late bool _tagged = _old?.tagged ?? false;

  /// Tags beim Öffnen und, wie sie hier geändert wurden.
  late final _tagsBefore = _old == null
      ? const <String>[]
      : context.read<AppState>().data.tagsOf(_old.id);
  late final _tags = [..._tagsBefore];
  late final _iconsBefore = {
    for (final t in _tagsBefore)
      t: ?context.read<AppState>().data.tagIcon(_old!.id, t),
  };
  late final _icons = {..._iconsBefore};
  late Audience _audience = _old?.audience ?? Audience.family;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Bitte einen Namen eingeben');
      return false;
    }
    final state = context.read<AppState>();
    if (!state.canUse(_audience)) {
      // Das Konto ist inzwischen ein Kinderkonto.
      setState(() => _audience = Audience.personal);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Listen nur für Eltern kann dein Konto nicht mehr '
              'anlegen. Bitte wähle neu, wer die Liste sieht.')));
      return false;
    }
    if (!await confirmAudience(context,
        from: _old?.audience, to: _audience,
        what: '„$name“ mit allen Einträgen')) {
      return false;
    }
    if (_old != null &&
        _old.audience != _audience &&
        !await state.hasImages(
            state.data.imageParts.where((p) => p.listId == _old.id))) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Einige Bilder dieser Liste fehlen noch auf diesem '
                'Gerät und gingen beim Umstellen verloren. Bitte starte die '
                'App neu, wenn sie online ist, oder entferne die Bilder.')));
      }
      return false;
    }
    final list = PlannerList(
      id: _old?.id ?? newListId(_audience),
      sort: _old?.sort ?? newSort(),
      name: name,
      icon: _icon,
      categoryId: _category,
      personId: _person,
      offers: _offers,
      showImages: _showImages,
      memo: _memo,
      tagged: _tagged,
    );
    late String id;
    // Der neue Name einer Liste, die andere nicht mehr sehen sollen, geht so
    // nicht erst noch an sie: gespeichert wird beides in einem Schritt.
    await state.update((d) {
      d.put(list);
      // Nur, was hier geändert wurde: Andere legen Tags auch beim Hinzufügen
      // von Einträgen an.
      for (final t in _tagsBefore) {
        if (!_tags.contains(t)) d.removeTag(list.id, t);
      }
      for (final t in _tags) {
        if (!_tagsBefore.contains(t)) d.addTag(list.id, t);
        if (_icons[t] != _iconsBefore[t]) {
          d.setTagIcon(list.id, t, _icons[t]);
        }
      }
      id = d.setAudience(list, _audience);
    });
    // In einer zugeklappten Gruppe wäre die Liste sonst nicht zu sehen.
    final group = _person ?? _category;
    if (group != null &&
        (_old == null || group != (_old.personId ?? _old.categoryId))) {
      await state.setCollapsed(group, false);
    }
    widget.onSaved?.call(id);
    return true;
  }

  Future<bool> _delete() async {
    final state = context.read<AppState>();
    if (!await confirmDelete(context,
        title: 'Liste löschen?',
        text: '„${_old!.name}“ wird mit allen Einträgen '
            '${switch (_old.audience) {
          Audience.family => 'bei allen ',
          Audience.parents => 'bei allen Eltern ',
          Audience.personal => '',
        }}gelöscht.')) {
      return false;
    }
    await state.delete(_old);
    return true;
  }

  Future<void> _newTag() async {
    final name = await askTag(context);
    if (name == null || !mounted) return;
    if (!_tags.any((t) => t.toLowerCase() == name.toLowerCase())) {
      setState(() => _tags.add(name));
    }
  }

  Future<void> _pickTagIcon(String tag) async {
    final picked = await pickTagIcon(context, tag, _icons[tag]);
    if (picked == null || !mounted) return;
    setState(() {
      if (picked.icon case final icon?) {
        _icons[tag] = icon;
      } else {
        _icons.remove(tag);
      }
    });
  }

  Future<void> _newCategory() async {
    final id = newId();
    await showEditor(context, CategoryEditor(newCategoryId: id));
    if (mounted && context.read<AppState>().data.category(id) != null) {
      setState(() => _category = id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = state.data;
    final people = data.people;
    return EditorFrame(
      title: _old == null ? 'Neue Liste' : 'Liste',
      onSave: _save,
      onDelete: _old == null ? null : _delete,
      children: [
        TextField(
          controller: _name,
          autofocus: _old == null,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
              labelText: 'Name',
              hintText: 'z. B. Supermarkt',
              prefixIcon: ListIcon(_icon),
              errorText: _error),
        ),
        if (AudiencePicker.offered(state, _old?.audience))
          AudiencePicker(
            title: 'Wer sieht die Liste?',
            value: _audience,
            old: _old?.audience,
            hint: ' Kategorien sehen weiterhin alle.',
            onChanged: (a) => setState(() => _audience = a),
          ),
        if (_old != null &&
            _audience != _old.audience &&
            data.share(_old.id) != null)
          const Text('Der Link zum Ansehen wird dabei zurückgezogen.'),
        const Text('Kategorie'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Ohne'),
              selected: data.category(_category) == null,
              onSelected: (_) => setState(() => _category = null),
            ),
            for (final c in data.categories)
              ChoiceChip(
                avatar: ListIcon(c.icon),
                showCheckmark: false,
                label: Text(c.name),
                selected: _category == c.id,
                onSelected: (_) => setState(() => _category = c.id),
              ),
            ActionChip(
              avatar: const Icon(Icons.add),
              label: const Text('Neue Kategorie'),
              onPressed: _newCategory,
            ),
          ],
        ),
        if (people.isNotEmpty) ...[
          const Text('Gehört zu'),
          PeoplePicker(
            people: people,
            single: true,
            selected: {?data.person(_person)?.id},
            onChanged: (v) => setState(() => _person = v.firstOrNull),
          ),
        ],
        if (!widget.forTasks)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Merkliste'),
            subtitle: const Text('Punkte ohne Haken und Termin, aus denen sich '
                'Aufgaben für andere Listen erstellen lassen'),
            value: _memo,
            onChanged: (v) => setState(() {
              _memo = v;
              if (v && _icon == 'list') _icon = 'idea';
            }),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Angebote'),
          subtitle: const Text(
              'Einträge nach Supermarkt sortiert, mit Preis und Gültigkeit'),
          value: _offers,
          onChanged: (v) => setState(() {
            _offers = v;
            if (v && _icon == 'list') _icon = 'offer';
          }),
        ),
        // Angebote sind schon nach Supermarkt gruppiert.
        if (!_offers)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Tags'),
            subtitle: const Text(
                'Einträge nach eigenen Tags gruppiert, nur für diese Liste'),
            value: _tagged,
            onChanged: (v) => setState(() => _tagged = v),
          ),
        if (_tagged && !_offers && _tags.isNotEmpty)
          Text('Tippe auf einen Tag, um ihm ein Icon zu geben.',
              style: Theme.of(context).textTheme.bodySmall),
        if (_tagged && !_offers)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in sortedByName(_tags))
                InputChip(
                  avatar: switch (_icons[t]) {
                    final icon? => ListIcon(icon),
                    null => const Icon(Icons.add_reaction_outlined),
                  },
                  label: Text(t),
                  tooltip: 'Icon für „$t“ wählen',
                  onPressed: () => _pickTagIcon(t),
                  deleteButtonTooltipMessage: 'Tag „$t“ entfernen',
                  onDeleted: () => setState(() {
                    _tags.remove(t);
                    _icons.remove(t);
                  }),
                ),
              ActionChip(
                avatar: const Icon(Icons.add),
                label: const Text('Neuer Tag'),
                onPressed: _newTag,
              ),
            ],
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Bilder in der Liste zeigen'),
          subtitle: const Text('Sonst erst beim Öffnen eines Eintrags'),
          value: _showImages,
          onChanged: (v) => setState(() => _showImages = v),
        ),
        const Text('Icon'),
        IconPicker(
            value: _icon, onChanged: (v) => setState(() => _icon = v)),
      ],
    );
  }
}

/// Kategorie anlegen oder ändern.
class CategoryEditor extends StatefulWidget {
  const CategoryEditor({super.key, this.category, this.newCategoryId});

  final ListCategory? category;
  final String? newCategoryId;

  @override
  State<CategoryEditor> createState() => _CategoryEditorState();
}

class _CategoryEditorState extends State<CategoryEditor> {
  late final _old = widget.category;
  late final _name = TextEditingController(text: _old?.name);
  late String _icon = _old?.icon ?? 'folder';
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Bitte einen Namen eingeben');
      return false;
    }
    await context.read<AppState>().put(ListCategory(
          id: _old?.id ?? widget.newCategoryId ?? newId(),
          sort: _old?.sort ?? newSort(),
          name: name,
          icon: _icon,
        ));
    return true;
  }

  Future<bool> _delete() async {
    final state = context.read<AppState>();
    if (!await confirmDelete(context,
        title: 'Kategorie löschen?',
        text: 'Die Listen darin bleiben erhalten, nur ohne '
            'Kategorie.')) {
      return false;
    }
    await state.delete(_old!);
    return true;
  }

  @override
  Widget build(BuildContext context) => EditorFrame(
        title: _old == null ? 'Neue Kategorie' : 'Kategorie',
        onSave: _save,
        onDelete: _old == null ? null : _delete,
        children: [
          TextField(
            controller: _name,
            autofocus: _old == null,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
                labelText: 'Name',
                hintText: 'z. B. Einkaufen',
                prefixIcon: ListIcon(_icon),
                errorText: _error),
          ),
          const Text('Icon'),
          IconPicker(
              value: _icon, onChanged: (v) => setState(() => _icon = v)),
        ],
      );
}

/// Auswahl einer der [lists] oder einer neuen Liste für Aufgaben.
class ListPicker extends StatelessWidget {
  const ListPicker(
      {super.key,
      required this.lists,
      required this.selected,
      required this.onChanged,
      this.missing = false});

  final List<PlannerList> lists;
  final String? selected;

  /// Darauf hinweisen, solange keine gewählt ist.
  final bool missing;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final l in lists)
                ChoiceChip(
                  avatar: ListIcon(l.icon),
                  showCheckmark: false,
                  label: l.audience != Audience.family
                      ? Row(mainAxisSize: MainAxisSize.min, children: [
                          Flexible(child: Text(l.name)),
                          const SizedBox(width: 4),
                          AudienceIcon(l.audience, size: 16),
                        ])
                      : Text(l.name),
                  selected: l.id == selected,
                  onSelected: (_) => onChanged(l.id),
                ),
              ActionChip(
                avatar: const Icon(Icons.add),
                label: const Text('Neue Liste'),
                onPressed: () => showEditor(
                    context,
                    ListEditor(
                        forTasks: true,
                        onSaved: (id) {
                          if (context.mounted) onChanged(id);
                        })),
              ),
            ],
          ),
          if (missing && selected == null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Bitte eine Liste wählen',
                  style:
                      TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
        ],
      );
}

/// Erstellt aus einem Punkt einer Merkliste eine Aufgabe.
class TaskButton extends StatelessWidget {
  const TaskButton(this.point, {super.key});

  final ListItem point;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Aufgabe aus „${point.text}“ erstellen',
        icon: const Icon(Icons.add_task),
        onPressed: () => showEditor(context, ItemEditor.task(point)),
      );
}

/// Listeneintrag ändern: Text, Termin, Wiederholung, Notiz, Links, Bilder,
/// Personen, bei Angeboten auch Markt, Preis und Gültigkeit, in Listen mit Tags der Tag.
class ItemEditor extends StatefulWidget {
  const ItemEditor({super.key, required this.item, required PlannerList this.list})
      : point = null;

  /// Neue Aufgabe aus [point], einem Punkt einer Merkliste. Er bleibt stehen.
  ItemEditor.task(ListItem this.point, {super.key})
      : list = null,
        item = ListItem(
            id: newId(),
            sort: newSort(),
            listId: '',
            text: point.text,
            note: point.note,
            links: point.links,
            store: point.store,
            price: point.price,
            validUntil: point.validUntil,
            tag: point.tag,
            personIds: point.personIds,
            steps: [for (final s in point.steps) s.withDone(false)]);

  final ListItem item;
  final ListItem? point;

  /// `null` = wird im Formular gewählt.
  final PlannerList? list;

  @override
  State<ItemEditor> createState() => _ItemEditorState();
}

class _ItemEditorState extends State<ItemEditor> {
  late final _old = widget.item;
  late final _text = TextEditingController(text: _old.text);
  late final _note = TextEditingController(text: _old.note);
  late final _store = TextEditingController(text: _old.store);
  late final _oldPrice = _old.price == null
      ? ''
      : (_old.price! / 100).toStringAsFixed(2).replaceAll('.', ',');
  late final _price = TextEditingController(text: _oldPrice);
  late DateTime? _due = _old.due;
  late bool _dueHasTime = _old.dueHasTime;
  late ItemRepeat? _repeat = _old.repeat;
  late ItemPause? _pause =
      _old.pausedOn(today()) ? _old.pause : null;
  late DateTime? _validUntil = _old.validUntil;
  late Set<String> _people = {
    // Unbekannte bleiben: Die Person kann noch im Abgleich fehlen.
    for (final id in _old.personIds)
      context.read<AppState>().data.person(id)?.id ?? id,
  };

  /// Gewählter Tag je Liste, solange nicht der bisherige gilt: Beim Verschieben
  /// stehen die der neuen Liste zur Wahl.
  final _tags = <String, String?>{};

  /// Hier angelegt, je Liste; kommt beim Speichern dorthin.
  final _newTags = <String, String>{};

  String? _tagIn(String listId) {
    for (final id in [listId, _old.listId]) {
      if (_tags.containsKey(id)) return _tags[id];
    }
    return _old.tag;
  }
  late final _steps = StepsController(_old.steps);
  late final _links = [..._old.links];
  final _added = PickedImages();
  final _removed = <String>{};
  bool _loadingImages = false;
  String? _textError;
  String? _priceError;

  /// Liste der letzten neuen Aufgabe, bis die App neu startet.
  static String? _lastList;
  String? _chosen;
  bool _listMissing = false;

  /// Liste, in die der Eintrag beim Speichern umzieht.
  String? _moveTo;

  PlannerList? _target(AppData data) {
    if (widget.list != null) return widget.list;
    final lists = data.taskLists;
    // Gibt es die gewählte nicht mehr, nicht still eine andere nehmen: Die
    // sehen womöglich mehr Leute.
    if (_chosen != null) {
      return lists.where((l) => l.id == _chosen).firstOrNull;
    }
    return lists.where((l) => l.id == _lastList).firstOrNull ??
        (lists.length == 1 ? lists.single : null);
  }

  @override
  void initState() {
    super.initState();
    if (widget.point case final point?) unawaited(_copyImages(point));
  }

  /// Die Aufgabe bekommt eigene Kopien: Sie bleiben, wenn der Punkt gelöscht
  /// wird, und gehen auch in eine Liste, die andere sehen.
  Future<void> _copyImages(ListItem point) async {
    final state = context.read<AppState>();
    final ids = {for (final p in state.data.imagePartsOf(point)) p.imageId};
    if (ids.isEmpty) return;
    _loadingImages = true;
    // Auch, wenn noch gar kein Bild vollständig ist: Der Hinweis braucht das
    // fertige Formular.
    await Future<void>.value();
    final images = state.data.imagesOf(point);
    final jpegs = [for (final i in images) await state.loadImage(i)];
    if (!mounted) return;
    setState(() {
      _loadingImages = false;
      _added.add([for (final j in jpegs.nonNulls) base64Encode(j)]);
    });
    if (images.length < ids.length || jpegs.contains(null)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Einige Bilder des Punktes fehlen noch auf diesem '
              'Gerät und sind nicht dabei.')));
    }
  }

  @override
  void dispose() {
    for (final c in [_text, _note, _store, _price]) {
      c.dispose();
    }
    _steps.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final target = _target(state.data);
    if (target == null) {
      setState(() => _listMissing = true);
      return false;
    }
    final isNew = widget.point != null;
    // Was die gewählte Liste nicht zeigt, bekommt eine neue Aufgabe nicht.
    final offer = !isNew || target.offers;
    var text = _text.text.trim();
    var price = offer ? parsePrice(_price.text) : null;
    // Preis hinter den Text geschrieben. Wer das Preisfeld selbst ändert, meint
    // den Text wörtlich.
    if (target.offers && text != _old.text && _price.text == _oldPrice) {
      final split = splitPrice(text);
      // Stand die Zahl schon vorher da, ist sie nicht neu als Preis gemeint.
      if (split.price != null && split.price != splitPrice(_old.text).price) {
        (:text, :price) = split;
      }
    }
    setState(() {
      _textError = text.isEmpty ? 'Bitte einen Text eingeben' : null;
      _priceError = offer && _price.text.trim().isNotEmpty && price == null
          ? 'z. B. 1,99'
          : null;
    });
    if (_textError != null || _priceError != null) return false;
    if (_loadingImages) {
      showImagesLoading(context);
      return false;
    }
    final steps = _steps.steps;
    if (steps.isNotEmpty &&
        !SyncService.fits(ListItem(
            id: _old.id,
            sort: _old.sort,
            listId: _old.listId,
            text: text,
            note: _note.text.trim(),
            links: _links,
            steps: steps))) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Der Eintrag ist zu lang. Bitte kürze Notiz oder '
              'Unteraufgaben.')));
      return false;
    }
    final moveTo = _moveTo == null ? null : state.data.list(_moveTo);
    if (_moveTo != null && moveTo == null) {
      setState(() => _moveTo = null);
      messenger.showSnackBar(const SnackBar(
          content: Text('Die gewählte Liste gibt es nicht mehr. '
              'Bitte wähle eine andere.')));
      return false;
    }
    if (moveTo != null &&
        !await confirmMove(context, [_old], moveTo, removed: _removed)) {
      return false;
    }
    final store = offer ? _store.text.trim() : '';
    final images = NewItemImage.all(_added.jpegs);
    var gone = false;
    var lost = false;
    var moved = <String>[];
    await state.update(images: {
      for (final i in images) ...i.contents,
    }, (d) {
      // Gerade woanders gelöscht, umgezogen oder zur Merkliste geworden.
      gone = isNew && !d.taskLists.any((l) => l.id == target.id);
      if (gone) return;
      // Erledigt wird in der Liste abgehakt, womöglich gerade woanders.
      final now = d.table(Kind.item)[_old.id] as ListItem?;
      // Verschoben oder gelöscht: Sonst stünde er danach doppelt da.
      lost = !isNew && now == null;
      if (lost) return;
      final toggled = now != null && now.done != _old.done;
      final tagList = moveTo?.id ?? target.id;
      // Auch in der bisherigen Liste: „Rückgängig“ führt dorthin zurück.
      for (final id in {tagList, _old.listId}) {
        final fresh = _newTags[id];
        if (fresh != null && _tags[id] == fresh) d.addTag(id, fresh);
      }
      // Die Pause gilt dann dem folgenden Eintrag, samt verschobenem Termin.
      final missed = toggled && _pause != null;
      final item = ListItem(
        id: _old.id,
        sort: _old.sort,
        listId: isNew ? target.id : _old.listId,
        text: text,
        done: (now ?? _old).done,
        doneBy: (now ?? _old).doneBy,
        guest: (now ?? _old).guest,
        doneAt: (now ?? _old).doneAt,
        due: missed ? now.due : _due,
        dueHasTime: missed ? now.dueHasTime : _due != null && _dueHasTime,
        // Wandert beim Abhaken zum nächsten Eintrag.
        repeat: toggled ? now.repeat : _repeat,
        pause: toggled ? now.pause : _pause,
        next: (now ?? _old).next,
        note: _note.text.trim(),
        links: _links,
        store: store.isEmpty ? null : store,
        price: price,
        validUntil: offer ? _validUntil : null,
        tag: isNew
            ? target.hasTags
                ? d.tagNamed(target.id, _tagIn(target.id))
                : null
            : _tagIn(_old.listId),
        personIds: [..._people],
        steps: ItemStep.merge(
            _old.steps, steps, (now ?? _old).steps),
      );
      d.put(item);
      if (missed) d.pause(now.next, _pause!.until);
      d.table(Kind.image).removeWhere(
          (_, p) => _removed.contains((p as ItemImagePart).imageId));
      for (final i in images) {
        i.addTo(d, item);
      }
      if (moveTo != null) {
        // Woanders gerade abgehakt: Dann zieht um, was darauf folgt.
        moved = d.moveItems([_old.id, if (toggled) ?now.next], moveTo.id);
        d.tagItems(moved, _tagIn(moveTo.id));
      }
    });
    if (gone) {
      if (mounted) setState(() => _listMissing = true);
      messenger.showSnackBar(SnackBar(
          content: Text('„${target.name}“ gibt es so nicht mehr. '
              'Bitte wähle eine andere Liste.')));
      return false;
    }
    if (lost) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(const SnackBar(
          content: Text('Diesen Eintrag hat inzwischen jemand verschoben oder '
              'gelöscht. Deine Änderung ist nicht gespeichert.')));
      return false;
    }
    if (moveTo != null) {
      showMoved(messenger, state,
          ids: moved,
          text: text,
          to: moveTo,
          from: _old.listId,
          onUndo: (d, back) => d.tagItems(back, _tagIn(_old.listId)));
    }
    if (isNew) {
      _lastList = target.id;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
            SnackBar(content: Text('Aufgabe steht auf „${target.name}“')));
    }
    return true;
  }

  Future<bool> _delete() async {
    await context.read<AppState>().delete(_old);
    return true;
  }

  Future<void> _addLink() async {
    final added = await askLink(context, _links);
    if (added == null || !mounted) return;
    setState(() => _links.add(added.link));
    if (added.search) await _pickImages(added.link);
  }

  /// Vom Gerät oder von der Seite [link].
  Future<void> _pickImages([String? link]) async {
    if (_loadingImages) return;
    final pick = link == null
        ? pickItemImages
        : (BuildContext c, VoidCallback l) => pickPageImages(c, link, l);
    final jpegs = await pick(context, () {
      if (mounted) setState(() => _loadingImages = true);
    });
    if (!mounted) return;
    setState(() {
      _loadingImages = false;
      _added.add(jpegs);
    });
  }

  Future<void> _pickNewTag(String listId) async {
    final data = context.read<AppState>().data;
    final name = await askTag(context);
    if (name == null || !mounted) return;
    setState(() {
      final known = data.tagNamed(listId, name);
      _tags[listId] = known ?? name;
      if (known == null) _newTags[listId] = name;
    });
  }

  Future<void> _pickMove() async {
    final id = await pickTargetList(context,
        what: '„${_old.text}“', selected: _moveTo ?? _old.listId);
    if (id == null || !mounted) return;
    setState(() => _moveTo = id == _old.listId ? null : id);
  }

  Widget _tagChips(AppData data, String listId) {
    final tag = _tagIn(listId);
    final added = _newTags[listId];
    final fresh = data.tagNamed(listId, added) == null ? added : null;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final t in sortedByName([...data.tagsOf(listId), ?fresh]))
          IconChoiceChip(
            label: t,
            icon: data.tagIcon(listId, t),
            selected: t.toLowerCase() == tag?.toLowerCase(),
            onSelected: (on) => setState(() => _tags[listId] = on ? t : null),
          ),
        ActionChip(
          avatar: const Icon(Icons.add),
          label: const Text('Neuer Tag'),
          onPressed: () => _pickNewTag(listId),
        ),
      ],
    );
  }

  Future<void> _pickDue() async {
    final d = await pickDay(context, _due ?? today());
    if (d == null || (_due != null && d == dayOf(_due!))) return;
    setState(() {
      _due = _dueHasTime && _due != null
          ? d.add(Duration(hours: _due!.hour, minutes: _due!.minute))
          : d;
      _repeat = _repeat?.startingAt(d);
      // Der gewählte Termin gilt, nicht mehr die Pause.
      _pause = null;
    });
  }

  Future<void> _pickRepeat(BuildContext field) async {
    final start = _pause?.from ?? _due ?? today();
    final r = await pickRepeat(field, current: _repeat, start: start);
    if (r == null) return;
    setState(() {
      final first = r.firstFrom(start);
      _repeat = r.startingAt(first, before: _repeat);
      if (_pause == null) {
        _due = first;
      } else {
        _pause = ItemPause(from: first, until: _pause!.until);
        _due = _pause!.dueIn(_repeat!, _due!);
      }
    });
  }

  Future<void> _pickPause() async {
    final withDate = await showDialog<bool>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Wiederholung pausieren'),
        children: [
          SimpleDialogOption(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Bis zu einem Datum')),
          SimpleDialogOption(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Bis ich sie fortsetze')),
          SimpleDialogOption(
              onPressed: () => Navigator.pop(c),
              child: const Text('Abbrechen')),
        ],
      ),
    );
    if (withDate == null || !mounted) return;
    DateTime? until;
    if (withDate) {
      final tomorrow = addDays(today(), 1);
      until = await pickDay(context, _pause?.until ?? tomorrow,
          first: tomorrow);
      if (until == null) return;
    }
    setState(() {
      _pause = ItemPause(from: _pause?.from ?? _due!, until: until);
      _due = _pause!.dueIn(_repeat!, _due!);
    });
  }

  void _resume() => setState(() {
        // Eine Pause, die noch gar nicht galt, hat auch nichts verschoben.
        _due = _old.pausedOn(today())
            ? _pause!.dueAfter(_repeat!, _due!, today())
            : _pause!.start(_due!);
        _pause = null;
      });

  Future<void> _pickTime() async {
    final t = await showTimePicker(
        context: context,
        initialTime: _dueHasTime
            ? TimeOfDay.fromDateTime(_due!)
            : const TimeOfDay(hour: 9, minute: 0));
    if (t == null) return;
    setState(() {
      _due = dayOf(_due!).add(Duration(hours: t.hour, minutes: t.minute));
      _dueHasTime = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final target = _target(data);
    final isNew = widget.point != null;
    final offers = target?.offers ?? false;
    // Auch, was aus einer Angebotsliste hierher verschoben wurde.
    final offer = offers ||
        !isNew &&
            (_old.store != null ||
                _old.price != null ||
                _old.validUntil != null);
    final memo = target?.memo ?? false;
    // Wer schon eingetragen ist, bleibt wählbar, auch ohne Konto.
    final people = {...data.people, ...data.assignedTo(_old)}.toList();
    // Nach dem Speichern steht der Eintrag dort.
    final tagList = data.list(_moveTo) ?? data.list(target?.id);
    return EditorFrame(
      title: isNew
          ? 'Neue Aufgabe'
          : offers
              ? 'Angebot'
              : memo
                  ? 'Punkt'
                  : 'Eintrag',
      saveLabel: isNew ? 'Erstellen' : 'Speichern',
      onSave: _save,
      onDelete: isNew ? null : _delete,
      sliver: StepsSliver(_steps, checkable: !memo && !_old.done && !isNew),
      after: [
        NewStepField(_steps),
        if (isNew) ...[
          const Text('Liste'),
          ListPicker(
            lists: data.taskLists,
            selected: target?.id,
            missing: _listMissing,
            onChanged: (id) => setState(() => _chosen = id),
          ),
        ],
        if (!isNew && !_old.done)
          PickerField(
            label: 'Liste',
            icon: Icons.drive_file_move_outlined,
            value: (data.list(_moveTo) ?? target)?.name,
            onTap: _pickMove,
          ),
        if (tagList != null && tagList.hasTags) ...[
          const Text('Tag'),
          _tagChips(data, tagList.id),
        ],
        if (people.isNotEmpty) ...[
          const Text('Für'),
          PeoplePicker(
            none: 'Niemand',
            people: people,
            selected: _people,
            onChanged: (v) => setState(() => _people = v),
          ),
        ],
        if (offer) ...[
          TextField(
            controller: _store,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
                labelText: 'Supermarkt',
                prefixIcon: Icon(Icons.storefront_outlined)),
          ),
          TextField(
            controller: _price,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
                labelText: 'Preis',
                suffixText: '€',
                errorText: _priceError),
          ),
          PickerField(
            label: 'Gültig bis',
            icon: Icons.event_available_outlined,
            value:
                _validUntil == null ? null : formatDateShort(_validUntil!),
            onTap: () async {
              final d = await pickDay(context, _validUntil ?? today());
              if (d != null) setState(() => _validUntil = d);
            },
            onClear: () => setState(() => _validUntil = null),
          ),
        ],
        if (!memo) ...[
          PickerField(
            label: 'Termin',
            icon: Icons.event_outlined,
            value: _due == null ? null : formatDateShort(_due!),
            onTap: _pickDue,
            onClear: () => setState(() {
              _due = null;
              _dueHasTime = false;
              _repeat = null;
              _pause = null;
            }),
          ),
          if (_due != null)
            PickerField(
              label: 'Uhrzeit',
              icon: Icons.schedule,
              value: _dueHasTime ? formatTime(_due!) : null,
              onTap: _pickTime,
              onClear: () => setState(() {
                _due = dayOf(_due!);
                _dueHasTime = false;
              }),
            ),
          if (!_old.done)
            Builder(
              builder: (field) => PickerField(
                label: 'Wiederholen',
                icon: Icons.repeat,
                value: _repeat?.label,
                onTap: () => _pickRepeat(field),
                onClear: () => setState(() {
                  _repeat = null;
                  _pause = null;
                }),
              ),
            ),
          if (!_old.done && _repeat != null)
            PickerField(
              label: 'Pause',
              icon: Icons.pause,
              value: _pause == null
                  ? null
                  : _pause!.until == null
                      ? 'Bis ich sie fortsetze'
                      : 'Bis ${formatDateShort(_pause!.until!)}',
              onTap: _pickPause,
              onClear: _resume,
            ),
        ],
        TextField(
          controller: _note,
          minLines: 2,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Notiz'),
        ),
        const Text('Links'),
        ItemLinksField(
          links: _links,
          onAdd: _addLink,
          onRemove: (l) => setState(() => _links.remove(l)),
          onSearch: _pickImages,
        ),
        const Text('Bilder'),
        ItemImagesField(
          images: [
            for (final i in data.imagesOf(_old))
              if (!_removed.contains(i.id)) i,
          ],
          added: _added.previews,
          loading: _loadingImages,
          onAdd: _pickImages,
          onRemove: (i) => setState(() => _removed.add(i.id)),
          onRemoveAdded: (i) => setState(() => _added.remove(i)),
        ),
      ],
      children: [
        TextField(
          controller: _text,
          textCapitalization: TextCapitalization.sentences,
          decoration:
              InputDecoration(labelText: 'Text', errorText: _textError),
        ),
      ],
    );
  }
}
