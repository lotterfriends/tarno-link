/// Eine neuere Version der App: das APK an einem GitHub-Release.
class AppRelease {
  const AppRelease(
      {required this.version,
      required this.url,
      required this.size,
      required this.sha256});

  final String version;
  final Uri url;
  final int size;

  /// Hexadezimal, klein geschrieben.
  final String sha256;

  String get file => url.pathSegments.last;

  static final _apk = RegExp(r'^tarno-link-(\d+(?:\.\d+){1,3})\.apk$');
  static final _sha256 = RegExp(r'^[0-9a-f]{64}$');

  /// Das APK aus der Antwort von `GET /repos/<repo>/releases/latest`.
  /// Größe und SHA-256 nennt GitHub zu jedem Anhang.
  static AppRelease? fromGitHub(Object? release) {
    final assets = release is Map ? release['assets'] : null;
    if (assets is! List) return null;
    for (final asset in assets) {
      if (asset
          case {
            'digest': final String digest,
            'size': final int size,
            'browser_download_url': final String url,
          } when digest.startsWith('sha256:')) {
        final found = AppRelease.fromJson(
            {'url': url, 'size': size, 'sha256': digest.substring(7)});
        if (found != null) return found;
      }
    }
    return null;
  }

  /// `null`, wenn etwas fehlt oder nicht passt. Ein Update ist ausführbarer
  /// Code, daher zählen nur verschlüsselte Downloads von GitHub selbst.
  static AppRelease? fromJson(Object? json) {
    if (json
        case {
          'url': final String raw,
          'size': final int size,
          'sha256': final String sha256,
        }) {
      final url = Uri.tryParse(raw);
      if (url == null ||
          url.scheme != 'https' ||
          url.host != 'github.com' ||
          url.pathSegments.isEmpty ||
          size <= 0 ||
          !_sha256.hasMatch(sha256)) {
        return null;
      }
      final version = _apk.firstMatch(url.pathSegments.last)?.group(1);
      if (version == null) return null;
      return AppRelease(version: version, url: url, size: size, sha256: sha256);
    }
    return null;
  }

  Map<String, Object?> toJson() =>
      {'url': url.toString(), 'size': size, 'sha256': sha256};

  /// Vergleicht zahlenweise: `1.10.0` ist neuer als `1.9.3`.
  bool isNewerThan(String installed) {
    List<int> parts(String v) =>
        [for (final p in v.split('+').first.split('.')) int.tryParse(p) ?? 0];
    final a = parts(version), b = parts(installed);
    for (var i = 0; i < a.length || i < b.length; i++) {
      final d = (i < a.length ? a[i] : 0) - (i < b.length ? b[i] : 0);
      if (d != 0) return d > 0;
    }
    return false;
  }
}

/// Fehler mit einer Meldung für die Anzeige.
class UpdateException implements Exception {
  UpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}
