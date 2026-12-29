import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'release.dart';
import 'update_platform.dart';

enum UpdateStatus { idle, checking, downloading, installing }

/// Version der App und Updates ohne Play Store: sucht in den GitHub-Releases
/// nach einer neueren Version, lädt und installiert sie auf Wunsch.
class UpdateService extends ChangeNotifier {
  UpdateService(
      {UpdatePlatform? platform,
      Future<String> Function()? installedVersion,
      DateTime Function()? now})
      : _platform = platform ?? UpdatePlatform(),
        _installedVersion = installedVersion ??
            (() async => (await PackageInfo.fromPlatform()).version),
        _now = now ?? DateTime.now;

  static final instance = UpdateService();

  /// Entwürfe und Vorabversionen nennt GitHub hier nicht.
  static final _latest = Uri.parse(
      'https://api.github.com/repos/lotterfriends/tarno-link/releases/latest');

  /// Frühestens nach dieser Zeit wird von selbst wieder gesucht. Android
  /// startet die App oft im Hintergrund, das soll nicht jedes Mal nachfragen.
  static const autoInterval = Duration(hours: 12);

  static const _kAuto = 'updateAuto';
  static const _kLastCheck = 'updateLastCheck';
  static const _kAvailable = 'updateAvailable';

  final UpdatePlatform _platform;
  final Future<String> Function() _installedVersion;
  final DateTime Function() _now;
  final _prefs = SharedPreferencesAsync();

  bool get supported => _platform.supported;

  /// Installierte Version.
  String? version;

  /// Neuere Version (auch aus der letzten Suche gemerkt).
  AppRelease? available;
  DateTime? lastCheck;
  bool auto = true;
  UpdateStatus status = UpdateStatus.idle;

  /// Fortschritt des Downloads (0–1).
  double progress = 0;
  String? error;

  bool get busy => status != UpdateStatus.idle;

  Timer? _timer;

  /// Beim Programmstart.
  Future<void> start() async {
    try {
      version = await _installedVersion();
      if (supported) await _restore();
    } on Exception catch (e) {
      debugPrint('Update: $e');
    }
    notifyListeners();
    if (!supported || version == null) return;
    if (available == null) await _platform.cleanup();
    _timer = Timer(const Duration(seconds: 10), _autoCheck);
  }

  Future<void> _restore() async {
    auto = await _prefs.getBool(_kAuto) ?? true;
    final at = await _prefs.getInt(_kLastCheck);
    lastCheck = at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
    final cached = await _prefs.getString(_kAvailable);
    if (cached == null) return;
    final release = AppRelease.fromJson(jsonDecode(cached));
    if (release != null && release.isNewerThan(version!)) {
      available = release;
    } else {
      await _prefs.remove(_kAvailable);
    }
  }

  void _autoCheck() {
    _timer = Timer(const Duration(hours: 1), _autoCheck);
    final last = lastCheck;
    if (!auto || busy) return;
    if (last != null && _now().difference(last).abs() < autoInterval) return;
    unawaited(check(quiet: true));
  }

  Future<void> setAuto(bool on) async {
    auto = on;
    notifyListeners();
    await _prefs.setBool(_kAuto, on);
  }

  /// Liefert `true`, wenn die Abfrage gelang (ob es ein Update gibt, steht in
  /// [available]). Mit [quiet] bleibt ein Fehler, etwa ohne Netz, unerwähnt.
  Future<bool> check({bool quiet = false}) =>
      _run(UpdateStatus.checking, quiet: quiet, () async {
        final release = AppRelease.fromGitHub(await _platform.fetch(_latest));
        final found =
            release != null && release.isNewerThan(version!) ? release : null;
        available = found;
        lastCheck = _now();
        await _prefs.setInt(_kLastCheck, lastCheck!.millisecondsSinceEpoch);
        found == null
            ? await _prefs.remove(_kAvailable)
            : await _prefs.setString(_kAvailable, jsonEncode(found.toJson()));
      });

  /// Lädt [available] und übergibt es dem Paketinstaller des Systems.
  Future<bool> install() => _run(UpdateStatus.downloading, () async {
        progress = 0;
        final path = await _platform.download(available!, onProgress: (p) {
          progress = p;
          notifyListeners();
        });
        status = UpdateStatus.installing;
        notifyListeners();
        await _platform.install(path);
      });

  Future<bool> _run(UpdateStatus next, Future<void> Function() action,
      {bool quiet = false}) async {
    if (!supported || version == null || busy) return false;
    status = next;
    error = null;
    notifyListeners();
    try {
      await action();
      return true;
    } on Exception catch (e) {
      debugPrint('Update: $e');
      if (!quiet) {
        error = e is UpdateException ? e.message : 'Das hat nicht geklappt';
      }
      return false;
    } finally {
      status = UpdateStatus.idle;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
