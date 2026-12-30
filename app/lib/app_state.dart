import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'accounts.dart';
import 'activity.dart';
import 'models.dart';
import 'notifier.dart';
import 'permissions.dart';
import 'repository.dart';
import 'sync/sync_records.dart';
import 'sync/sync_service.dart';
import 'sync/tab_coordination.dart';

/// Daten der App für die Oberfläche. Jede Änderung geht durch [update].
class AppState extends ChangeNotifier {
  AppState(
    this._repo,
    this.data, {
    this.themeMode = ThemeMode.system,
    this.localOnly = false,
    this.notify = false,
    Notifier? notifier,
    Stream<void> Function()? networkChanges,
  }) : _notifier = notifier ?? Notifier() {
    sync = SyncService(_repo.family,
        onRemoteData: _onRemoteData, networkChanges: networkChanges)
      ..addListener(_onSyncChanged);
    personalSync = SyncService(_repo.personal,
        leaderLockName: 'tarno-link-personal-sync-leader',
        onRemoteData: (next) => _replace(
            AppData.join(family: data, personal: next)),
        networkChanges: networkChanges);
    _tabs = otherTabChanges().listen((_) => _reload());
  }

  final Repository _repo;
  final Notifier _notifier;

  /// Abgleich mit der Familie und, davon getrennt, der persönlichen Listen
  /// zwischen den Geräten des eigenen Kontos.
  late final SyncService sync;
  late final SyncService personalSync;
  late final accounts = Accounts(this);
  late final StreamSubscription<void> _tabs;

  AppData data;
  ThemeMode themeMode;

  /// Ohne Konto, nur auf diesem Gerät.
  bool localOnly;

  /// Benachrichtigen, wenn andere etwas abhaken (nur dieses Gerät).
  bool notify;

  SyncAccount? _account;
  bool? _signedIn;
  bool? _backgroundSync;
  bool _rolesChecked = false;
  bool _openingPersonal = false;
  Timer? _personalRetry;
  bool _disposed = false;

  /// Warum sich der persönliche Bereich nicht öffnen lässt; solange liegen
  /// persönliche Listen nur auf diesem Gerät.
  String? personalError;

  /// Darf die App benutzt werden, oder ist zuerst eine Anmeldung nötig?
  bool get unlocked => sync.enabled || localOnly;

  /// Ohne Konto ist alles erlaubt.
  bool can(Permission p) => (sync.account?.role ?? Role.parent).can(p);

  /// Persönliche Listen gibt es nur mit Konto: Ohne sieht sie ohnehin niemand
  /// sonst.
  bool get canHavePersonal => sync.account != null;

  Future<void> startSync() async {
    await sync.start();
    if (sync.account case final account?) {
      await claimPersonal(account.id);
      await personalSync.start();
    }
  }

  void pauseSync() {
    sync.pause();
    personalSync.pause();
  }

  void resumeSync() {
    sync.resume();
    personalSync.resume();
  }

  /// Gibt es Änderungen, die der Server noch nicht hat? Ohne Abgleich ist
  /// alles Persönliche noch nicht dort.
  Future<bool> hasPending() async =>
      await sync.hasPending() ||
      (personalSync.enabled
          ? await personalSync.hasPending()
          : data.lists.any((l) => l.personal));

  /// Merkt sich, dass die persönlichen Listen auf diesem Gerät dem Konto
  /// [accountId] gehören. Meldet sich jemand anderes an, verschwinden sie.
  Future<void> claimPersonal(String accountId) async {
    if (await _repo.loadPersonalOwner() == accountId) return;
    // Auch ohne bekannten Besitzer: Was hier liegt, gehört dann jemand anderem.
    await _clearPersonal();
    await _repo.savePersonalOwner(accountId);
  }

  /// Liegen hier persönliche Listen, die nicht dem Konto [accountId] gehören?
  Future<bool> holdsForeignPersonal(String? accountId) async =>
      data.lists.any((l) => l.personal) &&
      (accountId == null || await _repo.loadPersonalOwner() != accountId);

  Future<void> _clearPersonal() async {
    personalError = null;
    await personalSync.disable();
    await _repo.exclusive(() => _repo.personal.saveAll(AppData()));
    await _repo.savePersonalOwner(null);
    _replace(data.part(personal: false));
  }

  void _openPersonal() {
    if (_openingPersonal ||
        personalSync.enabled ||
        sync.status != SyncStatus.online ||
        sync.account == null) {
      return;
    }
    _openingPersonal = true;
    unawaited(accounts.openPersonal().then((_) {
      if (_disposed) return;
      _openingPersonal = false;
      personalError = null;
      notifyListeners();
      // Inzwischen kann sich ein anderes Konto angemeldet haben.
      _openPersonal();
    }, onError: (Object e) {
      if (_disposed) return;
      _openingPersonal = false;
      personalError = '$e';
      notifyListeners();
      _personalRetry?.cancel();
      _personalRetry = Timer(const Duration(minutes: 1), _openPersonal);
      debugPrint('Persönliche Listen nicht abgeglichen: $e');
    }));
  }

  void _onSyncChanged() {
    // Den Verbindungsstatus zeigen nur die Einstellungen, die selbst zuhören.
    if (_signedIn != sync.enabled || _account != sync.account) {
      _signedIn = sync.enabled;
      _account = sync.account;
      notifyListeners();
    }
    _checkRoles();
    _openPersonal();
    _updateBackgroundSync();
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
        await Future.wait([sync.syncNow(timeout), personalSync.syncNow(timeout)]);
      });

  void _updateBackgroundSync() {
    final active = sync.enabled && notify;
    if (active == _backgroundSync) return;
    _backgroundSync = active;
    unawaited(_notifier.setBackgroundSync(active));
  }

  void _replace(AppData next) {
    data = next;
    notifyListeners();
  }

  void _onRemoteData(AppData next) {
    final account = sync.account;
    if (notify && account != null) {
      final checked =
          newlyChecked(data, next, me: account.id, since: account.since);
      for (final n in checkedNotices(next, checked)) {
        unawaited(_notifier.show(n.id, n.title, n.body));
      }
    }
    _replace(AppData.join(family: next, personal: data));
  }

  void _localChanged() {
    sync.localChanged();
    personalSync.localChanged();
  }

  /// Ein anderer Tab hat gespeichert.
  Future<void> _reload() async {
    localOnly = await _repo.loadFlag(Repository.kLocalOnly);
    _replace(await _repo.exclusive(_repo.load));
    _localChanged();
  }

  /// Ändert die Daten: immer auf dem gespeicherten Stand, damit keine
  /// Änderung aus dem Sync oder einem anderen Tab verloren geht.
  Future<void> update(void Function(AppData data) change) async {
    final next = await _repo.exclusive(() async {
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
  Future<void> setDone(ListItem item, bool done) => update((d) =>
      d.setDone(item.id, done, by: sync.account?.id, at: DateTime.now()));

  /// Beendet den Sync und entfernt alle Daten von diesem Gerät.
  Future<void> clear() async {
    await sync.disable();
    await _clearPersonal();
    await _repo.exclusive(() => _repo.saveAll(AppData()));
    localOnly = false;
    await _repo.saveFlag(Repository.kLocalOnly, false);
    _replace(AppData());
  }

  Future<void> useWithoutAccount() async {
    localOnly = true;
    notifyListeners();
    await _repo.saveFlag(Repository.kLocalOnly, true);
  }

  /// Gibt `false` zurück, wenn das Gerät keine Benachrichtigungen erlaubt.
  Future<bool> setNotify(bool on) async {
    if (on && !await _notifier.request()) return false;
    notify = on;
    notifyListeners();
    _updateBackgroundSync();
    await _repo.saveFlag(Repository.kNotify, on);
    return true;
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    notifyListeners();
    await _repo.saveThemeMode(mode);
  }

  @override
  void dispose() {
    _disposed = true;
    _tabs.cancel();
    _personalRetry?.cancel();
    sync
      ..removeListener(_onSyncChanged)
      ..dispose();
    personalSync.dispose();
    super.dispose();
  }
}
