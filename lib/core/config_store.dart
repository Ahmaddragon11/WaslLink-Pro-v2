import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// مخزن الإعدادات الدائم Home v6.0 — يحفظ 3 أجهزة (كمبيوتر + هاتف + تلفاز) وإعدادات الأداء
class WaslConfigStore {
  String deviceId;
  String deviceName;
  String fixedPin;
  String deviceMode; // auto | phone | tv
  String accentKey; // cyan | indigo | gold | emerald | crimson | violet
  bool glassEffects; // false افتراضياً لأعلى سرعة وأقل استهلاك رام
  double touchSensitivity;
  String? savedUnlockPin;
  String? savedUnlockPattern;
  String? trustedPeerId;
  String? trustedPeerName;
  String? trustedPeerIp;
  String? trustedPeerToken;
  // حفظ متعدد الأجهزة (phone, tv, pc)
  Map<String, Map<String, String>> savedPeers;
  bool autoReconnect;
  List<String> quickMessages;

  WaslConfigStore({
    required this.deviceId,
    required this.deviceName,
    required this.fixedPin,
    this.deviceMode = 'auto',
    this.accentKey = 'cyan',
    this.glassEffects = false,
    this.touchSensitivity = 1.65,
    this.savedUnlockPin,
    this.savedUnlockPattern,
    this.trustedPeerId,
    this.trustedPeerName,
    this.trustedPeerIp,
    this.trustedPeerToken,
    Map<String, Map<String, String>>? savedPeers,
    this.autoReconnect = true,
    List<String>? quickMessages,
  })  : savedPeers = savedPeers ?? {},
        quickMessages = quickMessages ??
            [
              'أحتاج الهاتف لدقيقة من فضلك',
              'انتهى الوقت المحدد، شكراً لتفهمك',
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
      baseDir = '${Platform.environment['APPDATA'] ?? Directory.current.path}${Platform.pathSeparator}WaslLink';
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? Directory.systemTemp.path;
      baseDir = '$home/Library/Application Support/WaslLink';
    } else if (Platform.isLinux) {
      final xdg = Platform.environment['XDG_CONFIG_HOME'];
      final home = Platform.environment['HOME'] ?? Directory.systemTemp.path;
      baseDir = (xdg != null && xdg.isNotEmpty) ? '$xdg/wasllink' : '$home/.config/wasllink';
    } else {
      baseDir = Directory.systemTemp.parent.path;
      if (!Directory(baseDir).existsSync()) baseDir = Directory.systemTemp.path;
      baseDir = '$baseDir/wasllink_cfg';
    }
    final dir = Directory(baseDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}config_v6.json');
  }

  static Future<WaslConfigStore> load({required String defaultName}) async {
    try {
      final f = await _configFile();
      if (await f.exists()) {
        final raw = jsonDecode(await f.readAsString());
        if (raw is Map<String, dynamic>) {
          final sp = <String, Map<String, String>>{};
          if (raw['savedPeers'] is Map) {
            (raw['savedPeers'] as Map).forEach((k, v) {
              if (v is Map) {
                sp[k.toString()] = v.map((ek, ev) => MapEntry(ek.toString(), ev.toString()));
              }
            });
          }
          return WaslConfigStore(
            deviceId: raw['deviceId']?.toString() ?? _randomHex(16),
            deviceName: raw['deviceName']?.toString() ?? defaultName,
            fixedPin: raw['fixedPin']?.toString() ?? _randomPin(),
            deviceMode: raw['deviceMode']?.toString() ?? 'auto',
            accentKey: raw['accentKey']?.toString() ?? 'cyan',
            glassEffects: raw['glassEffects'] == true,
            touchSensitivity: (raw['touchSensitivity'] as num?)?.toDouble() ?? 1.65,
            savedUnlockPin: raw['savedUnlockPin']?.toString(),
            savedUnlockPattern: raw['savedUnlockPattern']?.toString(),
            trustedPeerId: raw['trustedPeerId']?.toString(),
            trustedPeerName: raw['trustedPeerName']?.toString(),
            trustedPeerIp: raw['trustedPeerIp']?.toString(),
            trustedPeerToken: raw['trustedPeerToken']?.toString(),
            savedPeers: sp,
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

  void rememberPeer({
    required String role,
    required String id,
    required String name,
    required String ip,
    required String token,
  }) {
    savedPeers[role] = {
      'id': id,
      'name': name,
      'ip': ip,
      'token': token,
      'role': role,
    };
    trustedPeerId = id;
    trustedPeerName = name;
    trustedPeerIp = ip;
    trustedPeerToken = token;
  }

  Future<void> save() async {
    try {
      final f = await _configFile();
      await f.writeAsString(jsonEncode({
        'deviceId': deviceId,
        'deviceName': deviceName,
        'fixedPin': fixedPin,
        'deviceMode': deviceMode,
        'accentKey': accentKey,
        'glassEffects': glassEffects,
        'touchSensitivity': touchSensitivity,
        'savedUnlockPin': savedUnlockPin,
        'savedUnlockPattern': savedUnlockPattern,
        'trustedPeerId': trustedPeerId,
        'trustedPeerName': trustedPeerName,
        'trustedPeerIp': trustedPeerIp,
        'trustedPeerToken': trustedPeerToken,
        'savedPeers': savedPeers,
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
