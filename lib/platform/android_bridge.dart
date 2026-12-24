import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// الجسر الأصلي Infinity v5.0 — 50 ميزة تحكم وفحص عميق وفتح شاشة القفل وإنذار الحركة
class AndroidBridge {
  static const MethodChannel _channel =
      MethodChannel('com.ahmaddragon.wasllink/control');
  static const EventChannel _frameChannel =
      EventChannel('com.ahmaddragon.wasllink/frames');
  static const EventChannel _eventChannel =
      EventChannel('com.ahmaddragon.wasllink/events');

  static Stream<Uint8List>? _frameStream;
  static Stream<Map<String, dynamic>>? _nativeEvents;

  static Stream<Uint8List> get liveFrames {
    if (!Platform.isAndroid) return const Stream.empty();
    _frameStream ??= _frameChannel
        .receiveBroadcastStream()
        .where((e) => e is Uint8List)
        .cast<Uint8List>();
    return _frameStream!;
  }

  static Stream<Map<String, dynamic>> get nativeEvents {
    if (!Platform.isAndroid) return const Stream.empty();
    _nativeEvents ??= _eventChannel
        .receiveBroadcastStream()
        .where((e) => e is Map)
        .map((e) => Map<String, dynamic>.from(e as Map));
    return _nativeEvents!;
  }

  static Future<Map<String, dynamic>> checkPermissions() async {
    if (!Platform.isAndroid) return {};
    return (await _channel.invokeMapMethod<String, dynamic>('checkPermissions')) ?? {};
  }

  static Future<void> openAccessibilitySettings() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('openAccessibilitySettings');
  }

  static Future<void> openSystemSettings(String section) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('openSystemSettings', {'section': section});
  }

  static Future<void> requestNotificationPermission() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('requestNotificationPermission');
  }

  static Future<void> requestIgnoreBatteryOptimizations() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('requestIgnoreBatteryOptimizations');
  }

  static Future<void> setPersistentBackground(bool enable) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('setPersistentBackground', {'enable': enable});
  }

  static Future<bool> requestScreenCapture() async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('requestScreenCapture')) ?? false;
  }

  static Future<Map<String, dynamic>> getDeepDiagnostics() async {
    if (!Platform.isAndroid) return {};
    return (await _channel.invokeMapMethod<String, dynamic>('getDeepDiagnostics')) ?? {};
  }

  static Future<Map<String, dynamic>> getDeviceStatus() async {
    if (!Platform.isAndroid) return {};
    return (await _channel.invokeMapMethod<String, dynamic>('getDeviceStatus')) ?? {};
  }

  static Future<void> showNotification({
    required String title,
    required String body,
    bool urgent = false,
  }) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('showNotification', {
      'title': title,
      'body': body,
      'urgent': urgent,
    });
  }

  static Future<void> showFullScreenBanner({
    required String title,
    required String body,
    bool withSound = true,
  }) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('showFullScreenBanner', {
      'title': title,
      'body': body,
      'sound': withSound,
    });
  }

  static Future<void> showFloatingNote(String text) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('showFloatingNote', {'text': text});
  }

  static Future<void> triggerFakeCall({
    required String callerName,
    String subtitle = 'مكالمة واردة...',
  }) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('triggerFakeCall', {
      'caller': callerName,
      'subtitle': subtitle,
    });
  }

  static Future<void> speakText(String text, {bool loud = false}) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('speakText', {'text': text, 'loud': loud});
  }

  static Future<bool> setSystemAlarm({
    required int hour,
    required int minute,
    String label = 'منبه وصل لينك',
  }) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('setSystemAlarm', {
          'hour': hour,
          'minute': minute,
          'label': label,
        })) ??
        false;
  }

  static Future<void> setStreamConfig({
    int fps = 5,
    int quality = 48,
    int maxWidth = 540,
  }) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('setStreamConfig', {
      'fps': fps,
      'quality': quality,
      'maxWidth': maxWidth,
    });
  }

  static Future<Uint8List?> captureSingleFrame({bool silent = true}) async {
    if (!Platform.isAndroid) return null;
    return await _channel.invokeMethod<Uint8List>('captureSingleFrame', {'silent': silent});
  }

  static Future<bool> startLiveStream({int fps = 5, int quality = 48, int maxWidth = 540}) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('startLiveStream', {
          'fps': fps,
          'quality': quality,
          'maxWidth': maxWidth,
        })) ??
        false;
  }

  static Future<void> stopLiveStream() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('stopLiveStream');
  }

  static Future<bool> performTap(double x, double y) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('performTap', {'x': x, 'y': y})) ?? false;
  }

  static Future<bool> performLongPress(double x, double y) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('performLongPress', {'x': x, 'y': y})) ?? false;
  }

  static Future<bool> performSwipe(double x1, double y1, double x2, double y2,
      {int durationMs = 260}) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('performSwipe', {
          'x1': x1,
          'y1': y1,
          'x2': x2,
          'y2': y2,
          'durationMs': durationMs,
        })) ??
        false;
  }

  static Future<bool> performSmoothPath(List<Map<String, double>> points,
      {int durationMs = 220}) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('performSmoothPath', {
          'points': points,
          'durationMs': durationMs,
        })) ??
        false;
  }

  static Future<bool> wakeScreenOnly({bool swipeUp = false}) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('wakeScreenOnly', {'swipeUp': swipeUp})) ?? false;
  }

  static Future<bool> unlockPhoneWithPin(String pin, {String? launchPkg}) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('unlockPhoneWithPin', {
          'pin': pin,
          'launchPkg': launchPkg,
        })) ??
        false;
  }

  static Future<bool> unlockPhoneWithPattern(List<int> pattern, {String? launchPkg}) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('unlockPhoneWithPattern', {
          'pattern': pattern,
          'launchPkg': launchPkg,
        })) ??
        false;
  }

  static Future<bool> setMotionAlarm({
    required bool enabled,
    bool siren = true,
    double sensitivity = 2.6,
  }) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('setMotionAlarm', {
          'enabled': enabled,
          'siren': siren,
          'sensitivity': sensitivity,
        })) ??
        false;
  }

  static Future<bool> setScreenBrightness(int percent) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('setScreenBrightness', {'percent': percent})) ?? false;
  }

  static Future<bool> performGlobalAction(String action) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('performGlobalAction', {'action': action})) ?? false;
  }

  static Future<bool> inputText(String text) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('inputText', {'text': text})) ?? false;
  }

  static Future<void> setClipboard(String text) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('setClipboard', {'text': text});
  }

  static Future<String> getClipboard() async {
    if (!Platform.isAndroid) return '';
    return (await _channel.invokeMethod<String>('getClipboard')) ?? '';
  }

  static Future<void> setVolumeChannel(String channel, int percent) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('setVolumeChannel', {'channel': channel, 'percent': percent});
  }

  static Future<void> setRingerMode(String mode) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('setRingerMode', {'mode': mode});
  }

  static Future<void> vibratePattern(String pattern) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('vibratePattern', {'pattern': pattern});
  }

  static Future<void> setKeepScreenAwake(bool enable) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('setKeepScreenAwake', {'enable': enable});
  }

  static Future<void> setLockGuard(bool enable) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('setLockGuard', {'enable': enable});
  }

  static Future<void> setFocusGuard(String? pkg) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('setFocusGuard', {'package': pkg ?? ''});
  }

  static Future<void> toggleTorch(bool on) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('toggleTorch', {'on': on});
  }

  static Future<void> triggerTorchStrobe({int cycles = 6}) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('triggerTorchStrobe', {'cycles': cycles});
  }

  static Future<void> triggerSiren(bool play) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('triggerSiren', {'play': play});
  }

  static Future<void> mediaKey(String key) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('mediaKey', {'key': key});
  }

  static Future<List<Map<String, String>>> listInstalledApps() async {
    if (!Platform.isAndroid) return [];
    final raw = await _channel.invokeListMethod<dynamic>('listInstalledApps');
    if (raw == null) return [];
    return raw.map((e) => Map<String, String>.from(e as Map)).toList();
  }

  static Future<bool> launchApp(String packageName) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('launchApp', {'package': packageName})) ?? false;
  }

  static Future<void> openUrl(String url) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('openUrl', {'url': url});
  }

  static Future<List<Map<String, dynamic>>> listAudioTracks() async {
    if (!Platform.isAndroid) return [];
    final raw = await _channel.invokeListMethod<dynamic>('listAudioTracks');
    if (raw == null) return [];
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<bool> playLocalTrack(String path, String title) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('playLocalTrack', {'path': path, 'title': title})) ?? false;
  }

  static Future<void> pauseLocalTrack() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('pauseLocalTrack');
  }

  static Future<void> stopLocalTrack() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('stopLocalTrack');
  }

  static Future<List<Map<String, dynamic>>> listPhoneFiles({String category = 'all'}) async {
    if (!Platform.isAndroid) return [];
    final raw = await _channel.invokeListMethod<dynamic>('listPhoneFiles', {'category': category});
    if (raw == null) return [];
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<String?> readFileBase64(String path) async {
    if (!Platform.isAndroid) return null;
    return await _channel.invokeMethod<String>('readFileBase64', {'path': path});
  }

  static Future<String?> saveReceivedFile(String name, String b64) async {
    if (!Platform.isAndroid) return null;
    return await _channel.invokeMethod<String>('saveReceivedFile', {'name': name, 'b64': b64});
  }

  static Future<bool> isTvDevice() async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('isTvDevice')) ?? false;
  }

  static Future<bool> tvRemoteKey(String key) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('tvRemoteKey', {'key': key})) ?? false;
  }

  static Future<String?> getInitialQrLink() async {
    if (!Platform.isAndroid) return null;
    return await _channel.invokeMethod<String>('getInitialQrLink');
  }

  static Future<Map<String, dynamic>?> pickLocalFile() async {
    try {
      final res = await _channel.invokeMethod('pickLocalFile');
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return null;
  }

  static Future<String?> readFileChunk(String path, int offset, int length) async {
    try {
      return await _channel.invokeMethod<String>('readFileChunk', {
        'path': path,
        'offset': offset,
        'length': length,
      });
    } catch (_) {
      return null;
    }
  }

  static Future<bool> beginIncomingFile(String id, String name) async {
    try {
      return await _channel.invokeMethod<bool>('beginIncomingFile', {'id': id, 'name': name}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> appendIncomingChunk(String id, String b64) async {
    try {
      return await _channel.invokeMethod<bool>('appendIncomingChunk', {'id': id, 'b64': b64}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> finishIncomingFile(String id) async {
    try {
      return await _channel.invokeMethod<String>('finishIncomingFile', {'id': id});
    } catch (_) {
      return null;
    }
  }

  static Future<void> cancelIncomingFile(String id) async {
    try {
      await _channel.invokeMethod('cancelIncomingFile', {'id': id});
    } catch (_) {}
  }

  static Future<List<Map<String, dynamic>>> listReceivedFiles() async {
    try {
      final res = await _channel.invokeMethod<List<dynamic>>('listReceivedFiles');
      if (res == null) return [];
      return res.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<bool> openLocalFile(String path) async {
    try {
      return await _channel.invokeMethod<bool>('openLocalFile', {'path': path}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> deleteLocalFile(String path) async {
    try {
      return await _channel.invokeMethod<bool>('deleteLocalFile', {'path': path}) ?? false;
    } catch (_) {
      return false;
    }
  }
}
