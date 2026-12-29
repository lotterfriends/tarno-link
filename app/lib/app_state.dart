import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'models.dart';
import 'repository.dart';
import 'sync/sync_service.dart';
import 'sync/tab_coordination.dart';

/// Daten der App für die Oberfläche. Jede Änderung geht durch [update].
class AppState extends ChangeNotifier {
  AppState(this._repo, this.data, {this.themeMode = ThemeMode.system}) {
    sync = SyncService(_repo, onRemoteData: _replace);
    _tabs = otherTabChanges().listen((_) => _reload());
  }

  final Repository _repo;
  late final SyncService sync;
  late final StreamSubscription<void> _tabs;

  AppData data;
  ThemeMode themeMode;

  void _replace(AppData next) {
    data = next;
    notifyListeners();
  }

  /// Ein anderer Tab hat gespeichert.
  Future<void> _reload() async {
    _replace(await _repo.exclusive(_repo.load));
    sync.localChanged();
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
    sync.localChanged();
  }

  Future<void> put(Entity e) => update((d) => d.put(e));

  Future<void> delete(Entity e) => update((d) => d.delete(e));

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    notifyListeners();
    await _repo.saveThemeMode(mode);
  }

  @override
  void dispose() {
    _tabs.cancel();
    sync.dispose();
    super.dispose();
  }
}
