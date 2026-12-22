import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// الجسر الأصلي لخدمات أندرويد العميقة (Accessibility + MediaProjection + Torch + Audio + Files)
class AndroidBridge {
  static const MethodChannel _channel =
      MethodChannel('com.ahmaddragon.wasllink/control');
  static const EventChannel _frameChannel =
      EventChannel('com.ahmaddragon.wasllink/frames');

  static Stream<Uint8List>? _frameStream;

  static Stream<Uint8List> get liveFrames {
    if (!Platform.isAndroid) return const Stream.empty();
    _frameStream ??= _frameChannel
        .receiveBroadcastStream()
        .where((e) => e is Uint8List)
        .cast<Uint8List>();
    return _frameStream!;
  }

  static Future<Map<String, dynamic>> checkPermissions() async {
    if (!Platform.isAndroid) return {};
    final res =
        await _channel.invokeMapMethod<String, dynamic>('checkPermissions');
    return res ?? {};
  }

  static Future<void> openAccessibilitySettings() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('openAccessibilitySettings');
  }

  static Future<void> requestNotificationPermission() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('requestNotificationPermission');
  }

  static Future<bool> requestScreenCapture() async {
    if (!Platform.isAndroid) return false;
    final ok = await _channel.invokeMethod<bool>('requestScreenCapture');
    return ok ?? false;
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

  /// إطلاق رنّة تنبيه صوتية واهتزاز للفت الانتباه أو العثور على الهاتف
  static Future<void> playRingAlert({int durationMs = 1800}) async {
    if (!Platform.isAndroid) return;
    await _channel
        .invokeMethod('playRingAlert', {'duration': durationMs});
  }

  static Future<bool> performGlobalAction(String action) async {
    if (!Platform.isAndroid) return false;
    final ok = await _channel
        .invokeMethod<bool>('performGlobalAction', {'action': action});
    return ok ?? false;
  }

  static Future<bool> injectTap(double normX, double normY) async {
    if (!Platform.isAndroid) return false;
    final ok = await _channel.invokeMethod<bool>('injectTap', {
      'x': normX.clamp(0.0, 1.0),
      'y': normY.clamp(0.0, 1.0),
    });
    return ok ?? false;
  }

  static Future<bool> injectLongPress(double normX, double normY) async {
    if (!Platform.isAndroid) return false;
    final ok = await _channel.invokeMethod<bool>('injectLongPress', {
      'x': normX.clamp(0.0, 1.0),
      'y': normY.clamp(0.0, 1.0),
    });
    return ok ?? false;
  }

  static Future<bool> injectSwipe(
    double x1,
    double y1,
    double x2,
    double y2, {
    int durationMs = 240,
  }) async {
    if (!Platform.isAndroid) return false;
    final ok = await _channel.invokeMethod<bool>('injectSwipe', {
      'x1': x1.clamp(0.0, 1.0),
      'y1': y1.clamp(0.0, 1.0),
      'x2': x2.clamp(0.0, 1.0),
      'y2': y2.clamp(0.0, 1.0),
      'duration': durationMs,
    });
    return ok ?? false;
  }

  /// كتابة نص مباشرة داخل حقل الكتابة المفتوح على الهاتف
  static Future<bool> inputText(String text) async {
    if (!Platform.isAndroid) return false;
    final ok =
        await _channel.invokeMethod<bool>('inputText', {'text': text});
    return ok ?? false;
  }

  static Future<List<Map<String, String>>> listInstalledApps() async {
    if (!Platform.isAndroid) return [];
    final raw = await _channel.invokeListMethod<dynamic>('listApps');
    if (raw == null) return [];
    return raw.map((e) => Map<String, String>.from(e as Map)).toList();
  }

  static Future<bool> launchApp(String packageName) async {
    if (!Platform.isAndroid) return false;
    final ok = await _channel
        .invokeMethod<bool>('launchApp', {'package': packageName});
    return ok ?? false;
  }

  static Future<void> adjustVolume(String direction) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('adjustVolume', {'direction': direction});
  }

  static Future<bool> setRingerMode(String mode) async {
    if (!Platform.isAndroid) return false;
    final ok =
        await _channel.invokeMethod<bool>('setRingerMode', {'mode': mode});
    return ok ?? false;
  }

  static Future<bool> toggleTorch(bool enable) async {
    if (!Platform.isAndroid) return false;
    final ok =
        await _channel.invokeMethod<bool>('toggleTorch', {'enable': enable});
    return ok ?? false;
  }

  static Future<void> copyToClipboard(String text) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('copyToClipboard', {'text': text});
  }

  static Future<String?> saveReceivedFile(
      String fileName, Uint8List bytes) async {
    if (!Platform.isAndroid) return null;
    return await _channel.invokeMethod<String>('saveReceivedFile', {
      'name': fileName,
      'bytes': bytes,
    });
  }

  static Future<Map<String, dynamic>> getDeviceStatus() async {
    if (!Platform.isAndroid) return {};
    final res =
        await _channel.invokeMapMethod<String, dynamic>('getDeviceStatus');
    return res ?? {};
  }

  static Future<Uint8List?> takeSilentScreenshot({int quality = 55}) async {
    if (!Platform.isAndroid) return null;
    return await _channel
        .invokeMethod<Uint8List>('takeSilentScreenshot', {'quality': quality});
  }

  static Future<bool> startLiveStream({int fps = 6, int quality = 45}) async {
    if (!Platform.isAndroid) return false;
    final ok = await _channel.invokeMethod<bool>('startLiveStream', {
      'fps': fps.clamp(1, 15),
      'quality': quality.clamp(20, 85),
    });
    return ok ?? false;
  }

  static Future<void> stopLiveStream() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('stopLiveStream');
  }
}
