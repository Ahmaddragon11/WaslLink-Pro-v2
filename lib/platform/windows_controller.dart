import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

final class _Point extends Struct {
  @Int32()
  external int x;
  @Int32()
  external int y;
}

typedef _GetCursorPosNative = Int32 Function(Pointer<_Point> lpPoint);
typedef _GetCursorPosDart = int Function(Pointer<_Point> lpPoint);

typedef _SetCursorPosNative = Int32 Function(Int32 x, Int32 y);
typedef _SetCursorPosDart = int Function(int x, int y);

typedef _MouseEventNative = Void Function(
    Uint32 dwFlags, Uint32 dx, Uint32 dy, Int32 dwData, IntPtr dwExtraInfo);
typedef _MouseEventDart = void Function(
    int dwFlags, int dx, int dy, int dwData, int dwExtraInfo);

typedef _KeybdEventNative = Void Function(
    Uint8 bVk, Uint8 bScan, Uint32 dwFlags, IntPtr dwExtraInfo);
typedef _KeybdEventDart = void Function(
    int bVk, int bScan, int dwFlags, int dwExtraInfo);

typedef _LockWorkStationNative = Int32 Function();
typedef _LockWorkStationDart = int Function();

/// وحدة التحكم الأصلية بنظام ويندوز عبر Win32 FFI (خفيفة وسريعة جداً)
class WindowsController {
  static const int _mouseLeftDown = 0x0002;
  static const int _mouseLeftUp = 0x0004;
  static const int _mouseRightDown = 0x0008;
  static const int _mouseRightUp = 0x0010;
  static const int _mouseWheel = 0x0800;
  static const int _keyEventKeyUp = 0x0002;

  DynamicLibrary? _user32;
  _GetCursorPosDart? _getCursorPos;
  _SetCursorPosDart? _setCursorPos;
  _MouseEventDart? _mouseEvent;
  _KeybdEventDart? _keybdEvent;
  _LockWorkStationDart? _lockWorkStation;

  WindowsController() {
    if (Platform.isWindows) {
      _user32 = DynamicLibrary.open('user32.dll');
      _getCursorPos = _user32!
          .lookupFunction<_GetCursorPosNative, _GetCursorPosDart>(
              'GetCursorPos');
      _setCursorPos = _user32!
          .lookupFunction<_SetCursorPosNative, _SetCursorPosDart>(
              'SetCursorPos');
      _mouseEvent = _user32!
          .lookupFunction<_MouseEventNative, _MouseEventDart>('mouse_event');
      _keybdEvent = _user32!
          .lookupFunction<_KeybdEventNative, _KeybdEventDart>('keybd_event');
      _lockWorkStation = _user32!
          .lookupFunction<_LockWorkStationNative, _LockWorkStationDart>(
              'LockWorkStation');
    }
  }

  void moveMouseRelative(int dx, int dy) {
    if (!Platform.isWindows || _getCursorPos == null || _setCursorPos == null) {
      return;
    }
    final pt = calloc<_Point>();
    try {
      if (_getCursorPos!(pt) != 0) {
        _setCursorPos!(pt.ref.x + dx, pt.ref.y + dy);
      }
    } finally {
      calloc.free(pt);
    }
  }

  void clickMouse(String button) {
    if (!Platform.isWindows || _mouseEvent == null) return;
    if (button == 'right') {
      _mouseEvent!(_mouseRightDown, 0, 0, 0, 0);
      _mouseEvent!(_mouseRightUp, 0, 0, 0, 0);
    } else if (button == 'double') {
      _mouseEvent!(_mouseLeftDown, 0, 0, 0, 0);
      _mouseEvent!(_mouseLeftUp, 0, 0, 0, 0);
      _mouseEvent!(_mouseLeftDown, 0, 0, 0, 0);
      _mouseEvent!(_mouseLeftUp, 0, 0, 0, 0);
    } else {
      _mouseEvent!(_mouseLeftDown, 0, 0, 0, 0);
      _mouseEvent!(_mouseLeftUp, 0, 0, 0, 0);
    }
  }

  void scrollMouse(int delta) {
    if (!Platform.isWindows || _mouseEvent == null) return;
    _mouseEvent!(_mouseWheel, 0, 0, delta, 0);
  }

  void tapVirtualKey(int vk) {
    if (!Platform.isWindows || _keybdEvent == null) return;
    _keybdEvent!(vk, 0, 0, 0);
    _keybdEvent!(vk, 0, _keyEventKeyUp, 0);
  }

  void performShortcut(String name) {
    if (!Platform.isWindows || _keybdEvent == null) return;
    switch (name) {
      case 'enter':
        tapVirtualKey(0x0D);
        break;
      case 'backspace':
        tapVirtualKey(0x08);
        break;
      case 'escape':
        tapVirtualKey(0x1B);
        break;
      case 'space':
        tapVirtualKey(0x20);
        break;
      case 'up':
        tapVirtualKey(0x26);
        break;
      case 'down':
        tapVirtualKey(0x28);
        break;
      case 'left':
        tapVirtualKey(0x25);
        break;
      case 'right':
        tapVirtualKey(0x27);
        break;
      case 'alt_tab':
        _comboKey(0x12, 0x09);
        break;
      case 'win_d':
        _comboKey(0x5B, 0x44);
        break;
      case 'alt_f4':
        _comboKey(0x12, 0x73);
        break;
      case 'copy':
        _comboKey(0x11, 0x43);
        break;
      case 'paste':
        _comboKey(0x11, 0x56);
        break;
      case 'fullscreen':
        tapVirtualKey(0x46); // F key (YouTube/VLC)
        break;
    }
  }

  void _comboKey(int modVk, int keyVk) {
    _keybdEvent!(modVk, 0, 0, 0);
    _keybdEvent!(keyVk, 0, 0, 0);
    _keybdEvent!(keyVk, 0, _keyEventKeyUp, 0);
    _keybdEvent!(modVk, 0, _keyEventKeyUp, 0);
  }

  void mediaAction(String action) {
    switch (action) {
      case 'vol_up':
        tapVirtualKey(0xAF);
        break;
      case 'vol_down':
        tapVirtualKey(0xAE);
        break;
      case 'vol_mute':
        tapVirtualKey(0xAD);
        break;
      case 'play_pause':
        tapVirtualKey(0xB3);
        break;
      case 'next':
        tapVirtualKey(0xB0);
        break;
      case 'prev':
        tapVirtualKey(0xB1);
        break;
    }
  }

  /// كتابة نص عربي/إنجليزي بدقة عبر الحافظة مع انتظار قصير لتفادي السباق
  Future<void> typeText(String text) async {
    if (!Platform.isWindows || text.isEmpty) return;
    final b64 = base64Encode(utf8.encode(text));
    await Process.run('powershell', [
      '-NoProfile',
      '-WindowStyle',
      'Hidden',
      '-Command',
      'Set-Clipboard -Value ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String("$b64")))',
    ]);
    await Future.delayed(const Duration(milliseconds: 65));
    _comboKey(0x11, 0x56);
  }

  Future<void> powerAction(String action) async {
    if (!Platform.isWindows) return;
    switch (action) {
      case 'lock':
        _lockWorkStation?.call();
        break;
      case 'sleep':
        await Process.run(
            'rundll32.exe', ['powrprof.dll,SetSuspendState', '0,1,0']);
        break;
      case 'shutdown':
        await Process.run('shutdown', ['/s', '/t', '10']);
        break;
      case 'cancel_shutdown':
        await Process.run('shutdown', ['/a']);
        break;
    }
  }

  /// حفظ لقطة شاشة الهاتف على الكمبيوتر في مجلد الصور\WaslLink
  Future<String?> saveScreenshotToDisk(Uint8List jpegBytes) async {
    try {
      final home = Platform.environment['USERPROFILE'] ?? '.';
      final dir = Directory('$home\\Pictures\\WaslLink');
      if (!await dir.exists()) await dir.create(recursive: true);
      final ts = DateTime.now().millisecondsSinceEpoch;
      final file = File('${dir.path}\\phone_$ts.jpg');
      await file.writeAsBytes(jpegBytes);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// لقطة شاشة مضغوطة ومصغّرة (1024px) للكمبيوتر لنقل سريع نحو الهاتف
  Future<Uint8List?> captureScreenJpeg({int quality = 50}) async {
    if (!Platform.isWindows) return null;
    final psScript = '''
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
\$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
\$src = New-Object System.Drawing.Bitmap \$b.Width, \$b.Height
\$g = [System.Drawing.Graphics]::FromImage(\$src)
\$g.CopyFromScreen(\$b.Location, [System.Drawing.Point]::Empty, \$b.Size)
\$w = [Math]::Min(1024, \$b.Width)
\$h = [int](\$b.Height * (\$w / [double]\$b.Width))
\$dst = New-Object System.Drawing.Bitmap \$w, \$h
\$g2 = [System.Drawing.Graphics]::FromImage(\$dst)
\$g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::Bilinear
\$g2.DrawImage(\$src, 0, 0, \$w, \$h)
\$ms = New-Object System.IO.MemoryStream
\$enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { \$_.MimeType -eq 'image/jpeg' }
\$ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
\$ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]$quality)
\$dst.Save(\$ms, \$enc, \$ep)
[System.Convert]::ToBase64String(\$ms.ToArray())
\$g2.Dispose(); \$dst.Dispose(); \$g.Dispose(); \$src.Dispose(); \$ms.Dispose()
''';
    try {
      final res = await Process.run(
        'powershell',
        ['-NoProfile', '-WindowStyle', 'Hidden', '-Command', psScript],
      );
      if (res.exitCode == 0) {
        final out = (res.stdout as String).trim();
        if (out.isNotEmpty) return base64Decode(out);
      }
    } catch (_) {}
    return null;
  }
}
