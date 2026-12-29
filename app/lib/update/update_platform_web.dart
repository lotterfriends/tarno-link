import 'release.dart';

/// Im Browser ist jedes Neuladen das Update.
class UpdatePlatform {
  bool get supported => false;

  Future<Object?> fetch(Uri url) => throw UnsupportedError('Browser');

  Future<String> download(AppRelease release,
          {required void Function(double progress) onProgress}) =>
      throw UnsupportedError('Browser');

  Future<void> install(String path) async {}

  Future<void> cleanup() async {}
}
