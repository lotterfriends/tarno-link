import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'accounts.dart';
import 'activity.dart';
import 'calendar.dart';
import 'item_sort.dart';
import 'models.dart';
import 'notifier.dart';
import 'permissions.dart';
import 'pling.dart';
import 'repository.dart';
import 'shares.dart';
import 'sync/account_client.dart';
import 'sync/sync_protocol.dart';
import 'sync/sync_records.dart';
import 'sync/sync_service.dart';
import 'wall_time.dart';
import 'sync/tab_coordination.dart';

/// Abgleich der Listen, Tagebücher und Notizen, die nicht die ganze Familie
/// sieht: ein eigener Vault mit eigener Verbindung, den der Server nur
/// berechtigten Konten öffnet.
class PrivateArea {
  PrivateArea._(this.audience, this.sync);

  final Audience audience;
  final SyncService sync;

  /// Warum sich der Bereich nicht öffnen lässt; solange liegen seine Listen
  /// nur auf diesem Gerät.
  String? error;

  bool _opening = false;
  Timer? _retry;
}

/// Daten der App für die Oberfläche. Jede Änderung geht durch [update].
class AppState extends ChangeNotifier {
  AppState(
    this._repo,
    this.data, {
    this.themeMode = ThemeMode.system,
    this.localAccent,
    this.plingOn = true,
    this._pling = const Pling(),
    this.localOnly = false,
    this.notify = false,
    this.notifyEvents = false,
    this.collapsed = const {},
    this.itemSorts = const {},
    this.listCards = false,
    this.showAge = true,
    this.showBirthdays = true,
    Notifier? notifier,
    Stream<void> Function()? networkChanges,
  }) : _notifier = notifier ?? Notifier() {
    sync = SyncService(_repo.parts[Audience.family]!,
        onRemoteData: (next) => _onRemoteData(Audience.family, next),
        networkChanges: networkChanges,
        tabs: openTabChannel('tarno-link-present'))
      ..addListener(_onSyncChanged);
    PrivateArea area(Audience a) => PrivateArea._(
        a,
        SyncService(_repo.parts[a]!,
            leaderLockName: 'tarno-link-${a.name}-sync-leader',
            onRemoteData: (next) => _onRemoteData(a, next),
            networkChanges: networkChanges));
    personal = area(Audience.personal);
    parents = area(Audience.parents);
    parents.sync.addListener(_onParentsChanged);
    shares = Shares(this);
    _tabs = otherTabChanges().listen((_) => _reload());
  }

  final Repository _repo;
  final Notifier _notifier;
  final Pling _pling;

  /// Abgleich mit der Familie und, davon getrennt, der persönlichen Listen und
  /// der Listen nur für Eltern.
  late final SyncService sync;
  late final PrivateArea personal;
  late final PrivateArea parents;
  late final areas = [parents, personal];
  late final accounts = Accounts(this);
  late final Shares shares;
  late final StreamSubscription<void> _tabs;

  AppData data;
  ThemeMode themeMode;

  /// Akzentfarbe, die (noch) nicht beim Mitglied steht: ohne Konto gewählt
  /// oder bevor das Mitglied abgeglichen war. Sobald es da ist, zieht sie dorthin
  /// um, siehe [_moveAccent].
  int? localAccent;

  /// Ton, wenn man hier etwas abhakt (nur dieses Gerät).
  bool plingOn;

  /// Ohne Konto, nur auf diesem Gerät.
  bool localOnly;

  /// Benachrichtigen, wenn andere etwas abhaken (nur dieses Gerät).
  bool notify;

  /// Ebenso, wenn andere einen Termin eintragen.
  bool notifyEvents;

  /// Zugeklappte Gruppen der Listenübersicht (nur dieses Gerät): IDs von
  /// Kategorien und Personen.
  Set<String> collapsed;

  /// Gewählte Sortierung je Liste (nur dieses Gerät); fehlt sie, gilt die
  /// eigene Reihenfolge, siehe [AppData.moveItem].
  Map<String, ItemSort> itemSorts;

  /// Listenübersicht mit Karten statt schmaler Zeilen (nur dieses Gerät).
  bool listCards;

  /// Alter am Bild einer Person (nur dieses Gerät).
  bool showAge;

  /// Geburtstage im Kalender und überall sonst, wo Termine stehen (nur dieses
  /// Gerät).
  bool showBirthdays;

  /// Soll [e] hier zu sehen sein?
  bool shows(CalendarEntry e) => showBirthdays || e.birthdayOf == null;

  SyncAccount? _account;
  bool? _signedIn;
  Set<String> _present = const {};
  bool? _backgroundSync;
  bool _addingMember = false;
  bool _movingAccent = false;
  bool _rolesChecked = false;
  bool _checkingRole = false;
  bool _droppingParents = false;
  bool _disposed = false;

  /// Darf die App benutzt werden, oder ist zuerst eine Anmeldung nötig?
  bool get unlocked => sync.enabled || localOnly;

  /// Akzentfarbe der Person, die hier angemeldet ist (0xRRGGBB); `null` = die
  /// übliche.
  int? get accent => localAccent ?? data.member(sync.account?.id)?.accent;

  /// Ohne Konto ist alles erlaubt.
  bool can(Permission p) => (sync.account?.role ?? Role.parent).can(p);

  /// Darf dieses Konto Listen, Tagebücher und Notizen für [audience] haben? Ohne
  /// Konto gibt es nur gemeinsame, die sieht ohnehin niemand sonst.
  bool canUse(Audience audience) => switch (audience) {
        Audience.family => true,
        Audience.parents =>
          sync.account != null && can(Permission.parentLists),
        Audience.personal => sync.account != null,
      };

  Future<void> startSync() async {
    await _tidyImages();
    await sync.start();
    if (sync.account case final account?) {
      await claimPersonal(account.id);
      for (final area in areas) {
        if (canUse(area.audience)) await area.sync.start();
      }
    }
  }

  /// Hat [person] die App gerade offen? Bei einem Kind zählen die Konten, die
  /// zu ihm gehören.
  bool isOpenFor(Person person) => switch (person) {
        Member() => sync.present.contains(person.id),
        Child() =>
          data.accountsOf(person.id).any((m) => sync.present.contains(m.id)),
      };

  /// Jemand hat die App hier vor sich.
  void opened() => sync.setOpen(true);

  void pauseSync() {
    sync.setOpen(false);
    sync.pause();
    for (final area in areas) {
      area.sync.pause();
    }
  }

  DateTime _day = today();

  /// Baut die Ansichten neu auf, wenn ein neuer Tag begonnen hat.
  void refreshDay() {
    if (_day == today()) return;
    _day = today();
    notifyListeners();
  }

  void resumeSync() {
    opened();
    sync.resume();
    for (final area in areas) {
      area.sync.resume();
    }
  }

  /// Gibt es Änderungen, die der Server noch nicht hat?
  Future<bool> hasPending() async =>
      await sync.hasPending() ||
      await _areaPending(parents) ||
      await _areaPending(personal);

  /// Ohne Abgleich ist noch nichts aus [area] auf dem Server.
  Future<bool> _areaPending(PrivateArea area) async =>
      area.sync.enabled ? area.sync.hasPending() : _holds(area);

  bool _holds(PrivateArea area) =>
      data.lists.any((l) => l.audience == area.audience) ||
      data.diaries.any((d) => d.audience == area.audience) ||
      data.notes.any((n) => n.audience == area.audience);

  /// Merkt sich, dass die persönlichen Listen auf diesem Gerät dem Konto
  /// [accountId] gehören. Meldet sich jemand anderes an, verschwinden sie.
  Future<void> claimPersonal(String accountId) async {
    if (await _repo.loadPersonalOwner() == accountId) return;
    // Auch ohne bekannten Besitzer: Was hier liegt, gehört dann jemand anderem.
    await _clearArea(personal);
    await _repo.savePersonalOwner(accountId);
  }

  /// Gingen hier Listen verloren, wenn sich [accountId] anmeldet (`null` = ein
  /// neues Konto)? Das sind persönliche eines anderen Kontos und, falls das
  /// Konto die Listen nur für Eltern nicht behält ([keepsParents]), was davon
  /// der Server noch nicht hat.
  Future<bool> wouldDiscard(String? accountId,
          {required bool keepsParents}) async =>
      (_holds(personal) &&
          (accountId == null ||
              await _repo.loadPersonalOwner() != accountId)) ||
      (!keepsParents && await _areaPending(parents));

  Future<void> _tidyImages([Set<String> atOnce = const {}]) async {
    try {
      await _repo.tidyImages(atOnce: atOnce);
    } catch (e) {
      debugPrint('Bilder nicht aufgeräumt: $e');
    }
  }

  /// Sind die Inhalte aller [parts] auf diesem Gerät?
  Future<bool> hasImages(Iterable<ItemImagePart> parts) async {
    final needed = {for (final p in parts) p.file};
    if (needed.isEmpty) return true;
    try {
      return (await _repo.images.files()).containsAll(needed);
    } catch (e) {
      debugPrint('Bilder nicht geprüft: $e');
      return false;
    }
  }

  /// JPEG zu [image]; `null`, wenn es auf diesem Gerät fehlt.
  Future<Uint8List?> loadImage(ItemImage image) async {
    try {
      final parts = await Future.wait(
          [for (final p in image.parts) _repo.images.read(p.file)]);
      if (parts.contains(null)) return null;
      return base64Decode(parts.join());
    } catch (e) {
      debugPrint('Bild nicht geladen: $e');
      return null;
    }
  }

  Future<void> clearParents() => _clearArea(parents);

  /// Entfernt alles aus [area] von diesem Gerät, nicht vom Server.
  Future<void> _clearArea(PrivateArea area) async {
    area.error = null;
    await area.sync.disable();
    final files = <String>{};
    await _repo.exclusive(() async {
      final part = _repo.parts[area.audience]!;
      files.addAll((await part.load()).imageParts.map((p) => p.file));
      await part.saveAll(AppData());
    });
    await _tidyImages(files);
    if (area == personal) await _repo.savePersonalOwner(null);
    if (!_disposed) _replace(data.withPart(area.audience, AppData()));
  }

  void _open(PrivateArea area) {
    if (area._opening ||
        area.sync.enabled ||
        sync.status != SyncStatus.online ||
        !canUse(area.audience)) {
      return;
    }
    area._opening = true;
    final token = sync.account!.token;
    unawaited(accounts.openArea(area).then((_) {
      if (_disposed) return;
      area
        .._opening = false
        ..error = null;
      notifyListeners();
      // Inzwischen kann sich ein anderes Konto angemeldet haben.
      _open(area);
    }, onError: (Object e) {
      if (_disposed) return;
      area._opening = false;
      if (sync.account?.token != token) return _open(area);
      if (area == parents &&
          e is AccountException &&
          e.code == SyncErrorCode.forbidden) {
        // Wahrscheinlich ist dieses Konto jetzt ein Kinderkonto.
        unawaited(_checkParentRole());
      }
      area.error = '$e';
      notifyListeners();
      area._retry?.cancel();
      area._retry = Timer(const Duration(minutes: 1), () => _open(area));
      debugPrint('Bereich ${area.audience.name} nicht abgeglichen: $e');
    }));
  }

  /// Verweigert der Server den Bereich der Eltern, ist dieses Konto
  /// wahrscheinlich jetzt ein Kinderkonto. Die Verbindung der Familie erfährt
  /// das erst beim nächsten Verbinden.
  void _onParentsChanged() {
    if (parents.sync.forbidden &&
        parents.sync.account?.token == sync.account?.token) {
      unawaited(_checkParentRole());
    }
  }

  Future<void> _checkParentRole() async {
    if (_checkingRole || sync.account == null) return;
    _checkingRole = true;
    try {
      final role = await accounts.refreshRole();
      // Doch Elternteil: Dann kennt der Server den Bereich nicht mehr, etwa
      // nach einer Wiederherstellung. Neu öffnen lädt die Listen wieder hoch.
      if (role == Role.parent && parents.sync.forbidden && !_disposed) {
        await parents.sync.disable();
        _open(parents);
      }
    } catch (e) {
      // Beim nächsten Versuch des Abgleichs erneut.
      debugPrint('Rolle nicht abgefragt: $e');
    } finally {
      _checkingRole = false;
    }
  }

  /// Kinderkonten behalten nichts, was nur für Eltern ist.
  Future<void> _dropParents() async {
    if (_droppingParents ||
        sync.account == null ||
        canUse(Audience.parents) ||
        !(parents.sync.enabled || _holds(parents))) {
      return;
    }
    _droppingParents = true;
    try {
      await _keepUnsentParents(sync.account!.id);
      await _clearArea(parents);
    } finally {
      _droppingParents = false;
    }
  }

  /// Macht Elternlisten, die nur auf diesem Gerät liegen, zu persönlichen:
  /// War es vorher eine gemeinsame, ist die bei den anderen schon gelöscht, und
  /// sie wäre sonst ganz verloren.
  Future<void> _keepUnsentParents(String accountId) async {
    if (await _repo.loadPersonalOwner() != accountId) return;
    final enabled = parents.sync.enabled;
    final pending = await parents.sync.pendingNames();
    bool unsent(Entity e) =>
        !enabled || pending.contains('${e.kind.prefix}:${e.id}');
    List<PlannerList> only(AppData d) => [
          for (final l in d.lists)
            if (l.audience == Audience.parents &&
                unsent(l) &&
                d.itemsOf(l.id).every(unsent))
              l,
        ];
    List<Diary> onlyDiaries(AppData d) => [
          for (final b in d.diaries)
            if (b.audience == Audience.parents &&
                unsent(b) &&
                d.diaryEntriesOf(b.id).every(unsent))
              b,
        ];
    List<Note> onlyNotes(AppData d) => [
          for (final n in d.notes)
            if (n.audience == Audience.parents && unsent(n)) n,
        ];
    if (only(data).isEmpty &&
        onlyDiaries(data).isEmpty &&
        onlyNotes(data).isEmpty) {
      return;
    }
    await update((d) {
      for (final l in only(d)) {
        d.setAudience(l, Audience.personal);
      }
      for (final b in onlyDiaries(d)) {
        d.setDiaryAudience(b, Audience.personal);
      }
      for (final n in onlyNotes(d)) {
        d.setNoteAudience(n, Audience.personal);
      }
    });
    sync.notice = 'Dein Konto ist jetzt ein Kinderkonto. Was nur für '
        'Eltern und noch nicht abgeglichen war, ist jetzt persönlich.';
  }

  void _onSyncChanged() {
    // Den Verbindungsstatus zeigen nur die Einstellungen, die selbst zuhören.
    if (_signedIn != sync.enabled ||
        _account != sync.account ||
        !identical(_present, sync.present)) {
      _present = sync.present;
      _signedIn = sync.enabled;
      _account = sync.account;
      notifyListeners();
    }
    _addMember();
    _moveAccent();
    _checkRoles();
    unawaited(_dropParents());
    areas.forEach(_open);
    _updateBackgroundSync();
  }

  /// Trägt das eigene Konto in die Familie ein, falls es dort fehlt: Beim
  /// Registrieren kann die App vor dem letzten Schritt beendet worden sein.
  /// Erst nach dem Abgleich, dann ist sicher, dass es fehlt.
  void _addMember() {
    final account = sync.account;
    if (_addingMember ||
        account == null ||
        sync.status != SyncStatus.online ||
        data.member(account.id) != null) {
      return;
    }
    _addingMember = true;
    unawaited(update((d) {
      if (d.member(account.id) != null || sync.account?.id != account.id) {
        return;
      }
      d.put(Member(
          id: account.id,
          sort: newSort(),
          name: account.user,
          childRole: account.role == Role.child));
    }).whenComplete(() => _addingMember = false));
  }

  /// Gleicht einmal je Start die Rollen der Mitglieder mit dem Server ab:
  /// Konten aus älteren App-Versionen haben sie noch nicht in den Daten.
  void _checkRoles() {
    if (_rolesChecked ||
        sync.status != SyncStatus.online ||
        sync.account == null ||
        !can(Permission.manageFamily)) {
      return;
    }
    _rolesChecked = true;
    unawaited(accounts.members().then((_) {}, onError: (Object e) {
      // Beim nächsten Verbinden erneut versuchen.
      _rolesChecked = false;
      debugPrint('Rollen nicht abgeglichen: $e');
    }));
  }

  /// Erst aufrufen, wenn der Sync gestartet ist: Android holt darüber den
  /// Stand des Servers, auch bei geschlossener App.
  Future<void> listenBackground() =>
      _notifier.listen(() async {
        const timeout = Duration(seconds: 30);
        await Future.wait([
          sync.syncNow(timeout),
          for (final area in areas) area.sync.syncNow(timeout),
        ]);
        await shares.settle(timeout);
      });

  void _updateBackgroundSync() {
    final active = sync.enabled && (notify || notifyEvents);
    if (active == _backgroundSync) return;
    _backgroundSync = active;
    unawaited(_notifier.setBackgroundSync(active));
  }

  void _replace(AppData next) {
    data = next;
    notifyListeners();
    _moveAccent();
  }

  void _onRemoteData(Audience audience, AppData part) {
    final next = data.withPart(audience, part);
    final account = sync.account;
    if (account != null) {
      final SyncAccount(:id, :since) = account;
      if (notify) {
        _showChecked(next, newlyChecked(data, next, me: id, since: since));
      }
      if (notifyEvents) {
        final added = newEvents(data, next, me: id, since: since);
        _show(NoticeChannel.events, eventNotices(next, added));
      }
    }
    shares.remoteChange(() => _replace(next));
    if (next.hasLateEntries) unawaited(update((d) => d.adoptLateEntries()));
  }

  void _showChecked(AppData data, List<ListItem> checked) =>
      _show(NoticeChannel.checked, checkedNotices(data, checked));

  void _show(NoticeChannel channel, List<Notice> notices) {
    for (final n in notices) {
      unawaited(_notifier.show(channel, n));
    }
  }

  /// Überträgt, was Besucher freigegebener Listen abgehakt haben. Die anderen
  /// Geräte erfahren es wie jede Änderung über den Abgleich.
  Future<void> applyGuestChecks(
      List<({String listId, GuestCheck? check, DateTime at})> checks) async {
    final changed = <String>{};
    await update((d) {
      for (final (:listId, :check, :at) in checks) {
        final share = d.share(listId);
        final ms = at.millisecondsSinceEpoch;
        // Zurückgezogen, oder ein anderes Gerät war schneller.
        if (share == null || ms <= share.seen) continue;
        d.put(share.withSeen(ms));
        if (check != null && d.applyGuestCheck(listId, check, at)) {
          changed.add(check.itemId);
        }
      }
    });
    if (!notify) return;
    _showChecked(data, [
      for (final i in data.items)
        if (changed.contains(i.id) && i.done && i.guest != null) i,
    ]);
  }

  void _localChanged() {
    sync.localChanged();
    for (final area in areas) {
      area.sync.localChanged();
    }
  }

  /// Ein anderer Tab hat gespeichert.
  Future<void> _reload() async {
    localOnly = await _repo.loadFlag(Repository.kLocalOnly);
    localAccent = await _repo.loadAccent();
    // Benachrichtigungen zeigt der Tab, der die Verbindung zum Server hält.
    notify = await _repo.loadFlag(Repository.kNotify);
    notifyEvents = await _repo.loadFlag(Repository.kNotifyEvents);
    _replace(await _repo.exclusive(_repo.load));
    _localChanged();
  }

  /// Ändert die Daten: immer auf dem gespeicherten Stand, damit keine
  /// Änderung aus dem Sync oder einem anderen Tab verloren geht.
  ///
  /// [images] sind Inhalte neuer Bilder nach Datei, siehe [ItemImagePart].
  Future<void> update(void Function(AppData data) change,
      {Map<String, String> images = const {}}) async {
    final next = await _repo.exclusive(() async {
      // Zuerst: Ein Eintrag soll nie auf ein Bild verweisen, das fehlt.
      if (images.isNotEmpty) await _repo.images.write(images);
      final d = await _repo.load();
      change(d);
      await _repo.saveAll(d);
      return d;
    });
    _replace(next);
    _localChanged();
  }

  Future<void> put(Entity e) => update((d) => d.put(e));

  Future<void> delete(Entity e) => update((d) => d.delete(e));

  /// Hakt [item] ab (oder wieder auf) und merkt sich, wer das wann war.
  Future<void> setDone(ListItem item, bool done) {
    if (done) pling();
    return update((d) {
      d.setDone(item.id, done, by: sync.account?.id, at: DateTime.now());
      if (!done) return;
      final now = d.items.where((i) => i.id == item.id).firstOrNull;
      if (now?.next case final next?) markFollowed(next);
    });
  }

  Future<void> setStepDone(ListItem item, String stepId, bool done) {
    if (done) pling();
    return update((d) => d.setStepDone(item.id, stepId, done));
  }

  /// Was hier zuletzt durch Abhaken entstanden ist, und wann.
  (String, DateTime)? _followed;

  /// Merkt sich, dass [id] gerade auf etwas Abgehaktes folgt, siehe `Reappear`.
  void markFollowed(String id) => _followed = (id, DateTime.now());

  /// Nur kurz `true`, damit Späteres wie Scrollen nichts mehr ausblendet.
  bool justFollowed(String id) => switch (_followed) {
        (final last, final at) =>
          last == id &&
              DateTime.now().difference(at).abs() < const Duration(seconds: 1),
        null => false,
      };

  /// Der Ton nach dem Abhaken, wenn er eingeschaltet ist.
  void pling() {
    if (plingOn) _pling.play();
  }

  Future<void> resume(ListItem item) =>
      update((d) => d.resume(item.id, today()));

  /// Beendet den Sync und entfernt alle Daten von diesem Gerät.
  Future<void> clear() async {
    await sync.disable();
    for (final area in areas) {
      await _clearArea(area);
    }
    await _repo.exclusive(() => _repo.saveAll(AppData()));
    try {
      await _tidyImages(await _repo.images.files());
    } catch (e) {
      debugPrint('Bilder nicht gelöscht: $e');
    }
    localOnly = false;
    await _repo.saveFlag(Repository.kLocalOnly, false);
    localAccent = null;
    await _repo.saveAccent(null);
    collapsed = const {};
    await _repo.saveCollapsed(collapsed);
    itemSorts = const {};
    await _repo.saveItemSorts(itemSorts);
    _replace(AppData());
  }

  Future<void> useWithoutAccount() async {
    localOnly = true;
    notifyListeners();
    await _repo.saveFlag(Repository.kLocalOnly, true);
  }

  /// Beim Einschalten ist der Ton gleich zu hören.
  Future<void> setPlingOn(bool on) async {
    plingOn = on;
    pling();
    notifyListeners();
    await _repo.saveFlag(Repository.kPling, on);
  }

  /// Schaltet Benachrichtigungen für Abgehaktes und neue Termine; `null` lässt
  /// sie, wie sie sind. Gibt `false` zurück, wenn das Gerät keine erlaubt.
  Future<bool> setNotify({bool? checked, bool? events}) async {
    if ((checked == true || events == true) && !await _notifier.request()) {
      return false;
    }
    // Nur das Geschaltete speichern: Das andere kann ein anderer Tab geändert
    // haben.
    if (checked != null) {
      await _repo.saveFlag(Repository.kNotify, checked);
      notify = checked;
    }
    if (events != null) {
      await _repo.saveFlag(Repository.kNotifyEvents, events);
      notifyEvents = events;
    }
    notifyListeners();
    _updateBackgroundSync();
    return true;
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    notifyListeners();
    await _repo.saveThemeMode(mode);
  }

  Future<void> setShowAge(bool on) async {
    showAge = on;
    notifyListeners();
    await _repo.saveFlag(Repository.kShowAge, on);
  }

  Future<void> setShowBirthdays(bool on) async {
    showBirthdays = on;
    notifyListeners();
    await _repo.saveFlag(Repository.kShowBirthdays, on);
  }

  Future<void> setListCards(bool on) async {
    listCards = on;
    notifyListeners();
    await _repo.saveFlag(Repository.kListCards, on);
  }

  Future<void> setCollapsed(String id, bool on) async {
    if (collapsed.contains(id) == on) return;
    collapsed = on ? {...collapsed, id} : ({...collapsed}..remove(id));
    notifyListeners();
    await _repo.saveCollapsed(collapsed);
  }

  /// `null` = eigene Reihenfolge.
  Future<void> setItemSort(String listId, ItemSort? sort) async {
    if (itemSorts[listId] == sort) return;
    itemSorts = {
      for (final MapEntry(:key, :value) in itemSorts.entries)
        if (key != listId && data.list(key) != null) key: value,
      listId: ?sort,
    };
    notifyListeners();
    await _repo.saveItemSorts(itemSorts);
  }

  Future<void> setAccent(int? accent) async {
    final id = sync.account?.id;
    if (data.member(id) == null) {
      localAccent = accent;
      notifyListeners();
      return _repo.saveAccent(accent);
    }
    await update((d) {
      final member = d.member(id);
      if (member != null) d.put(member.copyWith(accent: () => accent));
    });
    await dropLocalAccent();
  }

  Future<void> dropLocalAccent() async {
    if (localAccent == null) return;
    localAccent = null;
    notifyListeners();
    await _repo.saveAccent(null);
  }

  void _moveAccent() {
    final accent = localAccent;
    if (_movingAccent ||
        accent == null ||
        data.member(sync.account?.id) == null) {
      return;
    }
    _movingAccent = true;
    unawaited(setAccent(accent).whenComplete(() => _movingAccent = false));
  }

  @override
  void dispose() {
    _disposed = true;
    _tabs.cancel();
    shares.dispose();
    sync
      ..removeListener(_onSyncChanged)
      ..dispose();
    parents.sync.removeListener(_onParentsChanged);
    for (final area in areas) {
      area._retry?.cancel();
      area.sync.dispose();
    }
    super.dispose();
  }
}
