import 'dart:convert';
import 'dart:typed_data';

/// بروتوكول وصل لينك برو v2.0 — اتصال محلي مشفر برمز PIN عبر WebSocket و UDP
class WaslProtocol {
  static const int discoveryPort = 45454;
  static const int controlPort = 45455;
  static const String discoveryMagic = 'WASLLINK_V2';

  // أنواع الإطارات الثنائية (بايت تعريفي في بداية الحزمة)
  static const int framePhoneScreenshot = 1;
  static const int framePhoneLive = 2;
  static const int framePcScreenshot = 3;
  static const int frameFileTransfer = 4;

  // المصادقة والنبض والحالة
  static const String cmdAuth = 'auth';
  static const String cmdAuthOk = 'auth_ok';
  static const String cmdAuthFail = 'auth_fail';
  static const String cmdPing = 'ping';
  static const String cmdPong = 'pong';
  static const String cmdStatus = 'status';
  static const String cmdStatusResponse = 'status_response';

  // أوامر تحكم الكمبيوتر بالهاتف (مستوى النظام العميق)
  static const String cmdPhoneNotify = 'phone_notify';
  static const String cmdPhoneRingAlert = 'phone_ring_alert';
  static const String cmdPhoneGlobalAction = 'phone_global_action';
  static const String cmdPhoneTap = 'phone_tap';
  static const String cmdPhoneLongPress = 'phone_long_press';
  static const String cmdPhoneSwipe = 'phone_swipe';
  static const String cmdPhoneInputText = 'phone_input_text';
  static const String cmdPhoneListApps = 'phone_list_apps';
  static const String cmdPhoneAppsResponse = 'phone_apps_response';
  static const String cmdPhoneLaunchApp = 'phone_launch_app';
  static const String cmdPhoneVolume = 'phone_volume';
  static const String cmdPhoneRingerMode = 'phone_ringer_mode';
  static const String cmdPhoneTorch = 'phone_torch';
  static const String cmdPhoneClipboard = 'phone_clipboard';
  static const String cmdPhoneScreenshot = 'phone_screenshot';
  static const String cmdPhoneStreamStart = 'phone_stream_start';
  static const String cmdPhoneStreamStop = 'phone_stream_stop';

  // أوامر تحكم الهاتف بالكمبيوتر
  static const String cmdPcMouseMove = 'pc_mouse_move';
  static const String cmdPcMouseClick = 'pc_mouse_click';
  static const String cmdPcMouseScroll = 'pc_mouse_scroll';
  static const String cmdPcKeyPress = 'pc_key_press';
  static const String cmdPcText = 'pc_text';
  static const String cmdPcMedia = 'pc_media';
  static const String cmdPcPower = 'pc_power';
  static const String cmdPcScreenshot = 'pc_screenshot';
  static const String cmdPcNotify = 'pc_notify';

  // نقل الملفات والردود
  static const String cmdFileMeta = 'file_meta';
  static const String cmdFileSaved = 'file_saved';
  static const String cmdAck = 'ack';
  static const String cmdError = 'error';

  static String encode(String type, [Map<String, dynamic>? data]) {
    return jsonEncode({
      'type': type,
      'ts': DateTime.now().millisecondsSinceEpoch,
      if (data != null) ...data,
    });
  }

  static Map<String, dynamic>? decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  static Uint8List packFrame(int frameKind, Uint8List payload) {
    final out = Uint8List(payload.length + 1);
    out[0] = frameKind;
    out.setRange(1, out.length, payload);
    return out;
  }

  static ({int kind, Uint8List bytes})? unpackFrame(Uint8List packet) {
    if (packet.length < 2) return null;
    return (kind: packet[0], bytes: packet.sublist(1));
  }
}

class DiscoveredDevice {
  final String name;
  final String role; // 'pc' أو 'phone'
  final String ip;
  final int port;
  final DateTime lastSeen;

  DiscoveredDevice({
    required this.name,
    required this.role,
    required this.ip,
    required this.port,
    required this.lastSeen,
  });

  @override
  bool operator ==(Object other) =>
      other is DiscoveredDevice && other.ip == ip && other.port == port;

  @override
  int get hashCode => Object.hash(ip, port);
}
