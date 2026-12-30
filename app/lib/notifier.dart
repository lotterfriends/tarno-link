import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'activity.dart';

/// Kategorien, die sich in den Einstellungen von Android einzeln regeln lassen.
/// Die Namen ([name]) kennt Android, nicht mehr ändern.
enum NoticeChannel {
  checked('Abgehakte Einträge', 'Wenn jemand aus der Familie etwas abhakt'),
  events('Neue Termine', 'Wenn jemand aus der Familie einen Termin einträgt');

  const NoticeChannel(this.label, this.description);
  final String label;
  final String description;
}

/// Benachrichtigungen auf Android und im Browser.
class Notifier {
  final _plugin = FlutterLocalNotificationsPlugin();
  static const _native = MethodChannel('tarnolink/background');
  Future<bool>? _ready;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> _init() => _ready ??= () async {
        try {
          return await _plugin.initialize(
                settings: const InitializationSettings(
                    android: AndroidInitializationSettings('ic_stat_notify')),
              ) ??
              false;
        } catch (e) {
          debugPrint('Benachrichtigungen nicht verfügbar: $e');
          return false;
        }
      }();

  /// Fragt nach der Erlaubnis; im Browser nur nach einem Klick aufrufen.
  Future<bool> request() async {
    if (!await _init()) return false;
    try {
      return await (_isAndroid
              ? _plugin
                  .resolvePlatformSpecificImplementation<
                      AndroidFlutterLocalNotificationsPlugin>()
                  ?.requestNotificationsPermission()
              : _plugin
                  .resolvePlatformSpecificImplementation<
                      WebFlutterLocalNotificationsPlugin>()
                  ?.requestNotificationsPermission()) ??
          false;
    } catch (e) {
      debugPrint('Erlaubnis für Benachrichtigungen: $e');
      return false;
    }
  }

  Future<void> show(NoticeChannel channel, Notice notice) async {
    if (!await _init()) return;
    try {
      await _plugin.show(
        id: notice.id,
        title: notice.title,
        body: notice.body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channel.name,
            channel.label,
            channelDescription: channel.description,
            // Kommt zur selben Liste etwas dazu, nicht noch einmal klingeln.
            onlyAlertOnce: true,
            styleInformation: BigTextStyleInformation(notice.body),
          ),
        ),
      );
    } catch (e) {
      // Zum Beispiel, weil die Erlaubnis inzwischen entzogen wurde.
      debugPrint('Benachrichtigung nicht gezeigt: $e');
    }
  }

  /// Android: auch bei geschlossener App etwa alle 15 Minuten abgleichen
  /// (siehe BackgroundSync.kt). [syncNow] gleicht dafür einmal ab.
  Future<void> listen(Future<void> Function() syncNow) async {
    if (!_isAndroid) return;
    _native.setMethodCallHandler((call) async {
      if (call.method == 'syncNow') await syncNow();
    });
    await _invoke('ready');
  }

  Future<void> setBackgroundSync(bool active) async {
    if (_isAndroid) await _invoke('setActive', active);
  }

  Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await _native.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      debugPrint('Kein Abgleich im Hintergrund');
    }
  }
}
