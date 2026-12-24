import 'dart:convert';
import 'dart:io';

class UpdateInfo {
  final String latestVersion;
  final String title;
  final String notes;
  final String releaseUrl;
  final String? assetUrl;
  final bool hasUpdate;

  const UpdateInfo({
    required this.latestVersion,
    required this.title,
    required this.notes,
    required this.releaseUrl,
    this.assetUrl,
    required this.hasUpdate,
  });
}

/// فاحص التحديثات التلقائي من GitHub Releases (بدون أي مكتبات إضافية)
class WaslAutoUpdater {
  static const String currentVersion = '6.3.0';
  static const String repoOwner = 'Ahmaddragon11';
  static const String repoName = 'WaslLink-Pro-v2';

  static List<int> _parseSemver(String raw) {
    final clean = raw.replaceAll(RegExp(r'^[^0-9]*'), '').split('-').first;
    final parts = clean.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    while (parts.length < 3) {
      parts.add(0);
    }
    return parts.take(3).toList();
  }

  static bool _isNewer(String remote, String local) {
    final r = _parseSemver(remote);
    final l = _parseSemver(local);
    for (var i = 0; i < 3; i++) {
      if (r[i] > l[i]) return true;
      if (r[i] < l[i]) return false;
    }
    return false;
  }

  static Future<UpdateInfo?> checkLatest() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri.parse(
        'https://api.github.com/repos/$repoOwner/$repoName/releases/latest',
      );
      final req = await client.getUrl(uri);
      req.headers.set('Accept', 'application/vnd.github+json');
      req.headers.set('User-Agent', 'WaslLink-Home/$currentVersion');
      final res = await req.close().timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return null;

      final body = await res.transform(utf8.decoder).join();
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return null;

      final tag = json['tag_name']?.toString() ?? currentVersion;
      final title = json['name']?.toString() ?? tag;
      final notes = json['body']?.toString() ?? '';
      final htmlUrl = json['html_url']?.toString() ??
          'https://github.com/$repoOwner/$repoName/releases';

      String? bestAsset;
      final assets = json['assets'];
      if (assets is List) {
        for (final a in assets) {
          if (a is! Map) continue;
          final name = (a['name']?.toString() ?? '').toLowerCase();
          final url = a['browser_download_url']?.toString();
          if (url == null) continue;
          if (Platform.isWindows && name.endsWith('.zip')) {
            bestAsset = url;
            break;
          }
          if (Platform.isAndroid && name.endsWith('.apk')) {
            if (name.contains('universal') || bestAsset == null) {
              bestAsset = url;
            }
          }
        }
      }

      return UpdateInfo(
        latestVersion: tag,
        title: title,
        notes: notes,
        releaseUrl: htmlUrl,
        assetUrl: bestAsset,
        hasUpdate: _isNewer(tag, currentVersion),
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
