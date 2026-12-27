import 'dart:convert';
import 'dart:typed_data';

/// بروتوكول وصل لينك إنفينيتي v5.0 — تحكم سلس + فتح القفل بالرمز/النمط + إنذار الحركة + أوامر تلقائية
class WaslProtocol {
  static const int discoveryPort = 45454;
  static const int controlPort = 45455;
  static const String discoveryMagic = 'WASLLINK_V6';

  // أنواع الإطارات الثنائية
  static const int framePhoneScreenshot = 1;
  static const int framePhoneLive = 2;
  static const int framePcScreenshot = 3;
  static const int frameFileToPhone = 4;
  static const int frameFileToPc = 5;
  static const int frameTvScreenshot = 6;
  static const int frameTvLive = 7;
  static const int frameFileChunk = 8;

  // المصادقة والربط الدائم والفحص الشامل
  static const String cmdAuth = 'auth';
  static const String cmdAuthOk = 'auth_ok';
  static const String cmdAuthFail = 'auth_fail';
  static const String cmdPing = 'ping';
  static const String cmdPong = 'pong';
  static const String cmdStatus = 'status';
  static const String cmdStatusResponse = 'status_response';
  static const String cmdDeepDiagnostics = 'deep_diagnostics';
  static const String cmdDeepDiagnosticsResponse = 'deep_diagnostics_response';

  // المؤقت والمنبه والسيناريوهات التلقائية
  static const String cmdPhoneSetTimer = 'phone_set_timer';
  static const String cmdPhoneCancelTimer = 'phone_cancel_timer';
  static const String cmdPhoneTimerTick = 'phone_timer_tick';
  static const String cmdPhoneSetAlarm = 'phone_set_alarm';
  static const String cmdPhoneRunMacro = 'phone_run_macro';

  // التحكم العميق والسلس وفتح شاشة القفل وإنذار الحركة
  static const String cmdPhoneGlobalAction = 'phone_global_action';
  static const String cmdPhoneTap = 'phone_tap';
  static const String cmdPhoneLongPress = 'phone_long_press';
  static const String cmdPhoneSwipe = 'phone_swipe';
  static const String cmdPhoneSmoothPath = 'phone_smooth_path';
  static const String cmdPhoneWake = 'phone_wake';
  static const String cmdPhoneUnlockPin = 'phone_unlock_pin';
  static const String cmdPhoneUnlockPattern = 'phone_unlock_pattern';
  static const String cmdPhoneMotionAlarm = 'phone_motion_alarm';
  static const String cmdPhoneMotionAlert = 'phone_motion_alert';
  static const String cmdPhoneBrightness = 'phone_brightness';
  static const String cmdPhoneFloatingNote = 'phone_floating_note';
  static const String cmdPhoneInputText = 'phone_input_text';
  static const String cmdPhoneListApps = 'phone_list_apps';
  static const String cmdPhoneAppsResponse = 'phone_apps_response';
  static const String cmdPhoneLaunchApp = 'phone_launch_app';
  static const String cmdPhoneOpenUrl = 'phone_open_url';
  static const String cmdPhoneVolume = 'phone_volume';
  static const String cmdPhoneSetChannelVolume = 'phone_set_channel_volume';
  static const String cmdPhoneRingerMode = 'phone_ringer_mode';
  static const String cmdPhoneVibrate = 'phone_vibrate';
  static const String cmdPhoneKeepAwake = 'phone_keep_awake';
  static const String cmdPhoneClipboard = 'phone_clipboard';
  static const String cmdPhonePullClipboard = 'phone_pull_clipboard';
  static const String cmdPhoneClipboardResponse = 'phone_clipboard_response';
  static const String cmdPhoneScreenshot = 'phone_screenshot';
  static const String cmdPhoneStreamStart = 'phone_stream_start';
  static const String cmdPhoneStreamStop = 'phone_stream_stop';
  static const String cmdStreamError = 'stream_error';
  static const String cmdStreamReady = 'stream_ready';
  static const String cmdTvRemoteKey = 'tv_remote_key';
  static const String cmdTvOpenUrl = 'tv_open_url';
  static const String cmdTvNotify = 'tv_notify';
  static const String cmdTvScreenshot = 'tv_screenshot';
  static const String cmdTvStreamStart = 'tv_stream_start';
  static const String cmdTvStreamStop = 'tv_stream_stop';
  static const String cmdTvMirrorClose = 'tv_mirror_close';
  static const String cmdHomeScene = 'home_scene';
  static const String cmdClipboardBroadcast = 'clipboard_broadcast';
  static const String cmdPcSpeakTts = 'pc_speak_tts';
  static const String cmdSilenceAll = 'silence_all';
  static const String cmdPhoneFocusGuard = 'phone_focus_guard';
  static const String cmdPhoneLockGuard = 'phone_lock_guard';

  // التنبيهات والوضع الصاخب واللافتة التفاعلية
  static const String cmdPhoneNotify = 'phone_notify';
  static const String cmdPhoneFullBanner = 'phone_full_banner';
  static const String cmdPhoneBannerAck = 'phone_banner_ack';
  static const String cmdPhoneRingAlert = 'phone_ring_alert';
  static const String cmdPhoneFakeCall = 'phone_fake_call';
  static const String cmdPhoneSpeakTts = 'phone_speak_tts';
  static const String cmdPhoneTorch = 'phone_torch';
  static const String cmdPhoneTorchStrobe = 'phone_torch_strobe';

  // الموسيقى والملفات
  static const String cmdPhoneListAudio = 'phone_list_audio';
  static const String cmdPhoneAudioResponse = 'phone_audio_response';
  static const String cmdPhoneAudioControl = 'phone_audio_control';
  static const String cmdPhoneListFiles = 'phone_list_files';
  static const String cmdPhoneFilesResponse = 'phone_files_response';
  static const String cmdPhonePullFile = 'phone_pull_file';
  static const String cmdFileMeta = 'file_meta';
  static const String cmdFileSaved = 'file_saved';

  // تحكم الهاتف بالكمبيوتر
  static const String cmdPcMouseMove = 'pc_mouse_move';
  static const String cmdPcMouseClick = 'pc_mouse_click';
  static const String cmdPcMouseButton = 'pc_mouse_button';
  static const String cmdPcMouseScroll = 'pc_mouse_scroll';
  static const String cmdPcKeyPress = 'pc_key_press';
  static const String cmdPcText = 'pc_text';
  static const String cmdPcMedia = 'pc_media';
  static const String cmdPcMacro = 'pc_macro';
  static const String cmdPcPower = 'pc_power';
  static const String cmdPcPowerTimer = 'pc_power_timer';
  static const String cmdPcOpenUrl = 'pc_open_url';
  static const String cmdPcScreenshot = 'pc_screenshot';
  static const String cmdPcNotify = 'pc_notify';


  // نقل الملفات المتقدم بالتدفق الجزئي (Chunked Transfer) + تصفح الكمبيوتر + التشخيص
  static const String cmdFileTransferStart = 'file_transfer_start';
  static const String cmdFileTransferComplete = 'file_transfer_complete';
  static const String cmdFileTransferCancel = 'file_transfer_cancel';
  static const String cmdFileTransferError = 'file_transfer_error';
  static const String cmdPcListFiles = 'pc_list_files';
  static const String cmdPcFilesResponse = 'pc_files_response';
  static const String cmdPcPullFile = 'pc_pull_file';
  static const String cmdPcDiagnostics = 'pc_diagnostics';
  static const String cmdPcDiagnosticsResponse = 'pc_diagnostics_response';
  static const String cmdPcLaunchApp = 'pc_launch_app';
  static const String cmdSharedNote = 'shared_note';

  static const String cmdAck = 'ack';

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
  final String deviceId;
  final String name;
  final String role;
  final String os;
  final String ip;
  final int port;
  final DateTime lastSeen;

  DiscoveredDevice({
    required this.deviceId,
    required this.name,
    required this.role,
    this.os = 'unknown',
    required this.ip,
    required this.port,
    required this.lastSeen,
  });

  @override
  bool operator ==(Object other) =>
      other is DiscoveredDevice && other.deviceId == deviceId;

  @override
  int get hashCode => deviceId.hashCode;
}


/// مساعد ذكي للتعرف على أنظمة التشغيل المختلفة عبر جميع الأجهزة
class WaslOsHelper {
  static String detectLocalOs(String role) {
    if (role == 'tv') return 'android_tv';
    if (const bool.fromEnvironment('dart.library.js_util')) return 'web';
    try {
      // ignore: avoid_relative_lib_imports
      return _runtimeOs(role);
    } catch (_) {
      return role;
    }
  }

  static String _runtimeOs(String role) => role == 'pc' ? 'desktop' : (role == 'tv' ? 'android_tv' : 'android');

  static String label(String os) {
    return switch (os) {
      'windows' => 'Windows',
      'linux' => 'Linux',
      'macos' => 'macOS',
      'android' => 'Android',
      'android_tv' => 'Android TV',
      'ios' => 'iOS',
      'tv' => 'Android TV',
      'pc' => 'Desktop PC',
      'phone' => 'Smartphone',
      _ => 'جهاز متصل',
    };
  }
}
