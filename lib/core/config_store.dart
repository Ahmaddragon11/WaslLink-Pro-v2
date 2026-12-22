import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// مخزن الإعدادات الدائم Infinity v5.0
class WaslConfigStore {
  String deviceId;
  String deviceName;
  String fixedPin;
  String accentKey; // cyan | indigo | gold | emerald | crimson | violet
  String glassIntensity; // low | medium | high
  bool liteMode; // وضع الأداء الخفيف لأجهزة 2GB/4GB RAM
  double touchSensitivity; // 0.8 .. 3.5
  String? savedUnlockPin;
  String? savedUnlockPattern;
  String? trustedPeerId;
  String? trustedPeerName;
  String? trustedPeerIp;
  String? trustedPeerToken;
  bool autoReconnect;
  List<String> quickMessages;

  WaslConfigStore({
    required this.deviceId,
    required this.deviceName,
    required this.fixedPin,
    this.accentKey = 'cyan',
    this.glassIntensity = 'medium',
    this.liteMode = false,
    this.touchSensitivity = 1.65,
    this.savedUnlockPin,
    this.savedUnlockPattern,
    this.trustedPeerId,
    this.trustedPeerName,
    this.trustedPeerIp,
    this.trustedPeerToken,
    this.autoReconnect = true,
    List<String>? quickMessages,
  }) : quickMessages = quickMessages ??
            [
              'أمي، أحتاج الهاتف لدقيقة من فضلك',
              'انتهى وقت الهاتف حالياً، شكراً لتفهمك',
              'يرجى الانتباه للرسالة من الكمبيوتر',
            ];

  static String _randomHex(int len) {
    final rng = Random.secure();
    const chars = 'abcdef0123456789';
    return List.generate(len, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  static String _randomPin() {
    final rng = Random.secure();
    return (100000 + rng.nextInt(900000)).toString();
  }

  static Future<File> _configFile() async {
    String baseDir;
    if (Platform.isWindows) {
      baseDir = '${Platform.environment['APPDATA'] ?? Directory.current.path}\WaslLink';
    } else {
      baseDir = Directory.systemTemp.parent.path;
      if (!Directory(baseDir).existsSync()) baseDir = Directory.systemTemp.path;
      baseDir = '$baseDir/wasllink_cfg';
    }
    final dir = Directory(baseDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}config_v5.json');
  }

  static Future<WaslConfigStore> load({required String defaultName}) async {
    try {
      final f = await _configFile();
      if (await f.exists()) {
        final raw = jsonDecode(await f.readAsString());
        if (raw is Map<String, dynamic>) {
          return WaslConfigStore(
            deviceId: raw['deviceId']?.toString() ?? _randomHex(16),
            deviceName: raw['deviceName']?.toString() ?? defaultName,
            fixedPin: raw['fixedPin']?.toString() ?? _randomPin(),
            accentKey: raw['accentKey']?.toString() ?? 'cyan',
            glassIntensity: raw['glassIntensity']?.toString() ?? 'medium',
            liteMode: raw['liteMode'] == true,
            touchSensitivity: (raw['touchSensitivity'] as num?)?.toDouble() ?? 1.65,
            savedUnlockPin: raw['savedUnlockPin']?.toString(),
            savedUnlockPattern: raw['savedUnlockPattern']?.toString(),
            trustedPeerId: raw['trustedPeerId']?.toString(),
            trustedPeerName: raw['trustedPeerName']?.toString(),
            trustedPeerIp: raw['trustedPeerIp']?.toString(),
            trustedPeerToken: raw['trustedPeerToken']?.toString(),
            autoReconnect: raw['autoReconnect'] != false,
            quickMessages: (raw['quickMessages'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList(),
          );
        }
      }
    } catch (_) {}

    final fresh = WaslConfigStore(
      deviceId: _randomHex(16),
      deviceName: defaultName,
      fixedPin: _randomPin(),
    );
    await fresh.save();
    return fresh;
  }

  Future<void> save() async {
    try {
      final f = await _configFile();
      await f.writeAsString(jsonEncode({
        'deviceId': deviceId,
        'deviceName': deviceName,
        'fixedPin': fixedPin,
        'accentKey': accentKey,
        'glassIntensity': glassIntensity,
        'liteMode': liteMode,
        'touchSensitivity': touchSensitivity,
        'savedUnlockPin': savedUnlockPin,
        'savedUnlockPattern': savedUnlockPattern,
        'trustedPeerId': trustedPeerId,
        'trustedPeerName': trustedPeerName,
        'trustedPeerIp': trustedPeerIp,
        'trustedPeerToken': trustedPeerToken,
        'autoReconnect': autoReconnect,
        'quickMessages': quickMessages,
      }));
    } catch (_) {}
  }

  String ensureTrustedToken() {
    trustedPeerToken ??= _randomHex(32);
    return trustedPeerToken!;
  }
}
