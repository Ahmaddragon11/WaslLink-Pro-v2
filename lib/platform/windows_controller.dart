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

class WindowsController {
  static const int _mouseLeftDown = 0x0002;
  static const int _mouseLeftUp = 0x0004;
  static const int _mouseRightDown = 0x0008;
  static const int _mouseRightUp = 0x0010;
  static const int _mouseWheel = 0x0800;
  static const int _mouseHWheel = 0x01000;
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
          .lookupFunction<_GetCursorPosNative, _GetCursorPosDart>('GetCursorPos');
      _setCursorPos = _user32!
          .lookupFunction<_SetCursorPosNative, _SetCursorPosDart>('SetCursorPos');
      _mouseEvent = _user32!
          .lookupFunction<_MouseEventNative, _MouseEventDart>('mouse_event');
      _keybdEvent = _user32!
          .lookupFunction<_KeybdEventNative, _KeybdEventDart>('keybd_event');
      _lockWorkStation = _user32!
          .lookupFunction<_LockWorkStationNative, _LockWorkStationDart>('LockWorkStation');
    }
  }

  void moveMouseRelative(int dx, int dy) {
    if (!Platform.isWindows || _getCursorPos == null || _setCursorPos == null) return;
    final pt = calloc<_Point>();
    try {
      if (_getCursorPos!(pt) != 0) _setCursorPos!(pt.ref.x + dx, pt.ref.y + dy);
    } finally {
      calloc.free(pt);
    }
  }

  void mouseButtonState(String button, bool down) {
    if (!Platform.isWindows || _mouseEvent == null) return;
    final flag = button == 'right'
        ? (down ? _mouseRightDown : _mouseRightUp)
        : (down ? _mouseLeftDown : _mouseLeftUp);
    _mouseEvent!(flag, 0, 0, 0, 0);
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

  void scrollMouse(int delta, {bool horizontal = false}) {
    if (!Platform.isWindows || _mouseEvent == null) return;
    _mouseEvent!(horizontal ? _mouseHWheel : _mouseWheel, 0, 0, delta, 0);
  }

  void tapVirtualKey(int vk) {
    if (!Platform.isWindows || _keybdEvent == null) return;
    _keybdEvent!(vk, 0, 0, 0);
    _keybdEvent!(vk, 0, _keyEventKeyUp, 0);
  }

  void performShortcut(String name) {
    if (!Platform.isWindows || _keybdEvent == null) return;
    switch (name) {
      case 'enter': tapVirtualKey(0x0D); break;
      case 'backspace': tapVirtualKey(0x08); break;
      case 'escape': tapVirtualKey(0x1B); break;
      case 'space': tapVirtualKey(0x20); break;
      case 'up': tapVirtualKey(0x26); break;
      case 'down': tapVirtualKey(0x28); break;
      case 'left': tapVirtualKey(0x25); break;
      case 'right': tapVirtualKey(0x27); break;
      case 'alt_tab': _comboKey(0x12, 0x09); break;
      case 'win_d': _comboKey(0x5B, 0x44); break;
      case 'win_m': _comboKey(0x5B, 0x4D); break;
      case 'alt_f4': _comboKey(0x12, 0x73); break;
      case 'copy': _comboKey(0x11, 0x43); break;
      case 'paste': _comboKey(0x11, 0x56); break;
      case 'undo': _comboKey(0x11, 0x5A); break;
      case 'redo': _comboKey(0x11, 0x59); break;
      case 'select_all': _comboKey(0x11, 0x41); break;
      case 'save': _comboKey(0x11, 0x53); break;
      case 'new_tab': _comboKey(0x11, 0x54); break;
      case 'close_tab': _comboKey(0x11, 0x57); break;
      case 'fullscreen': tapVirtualKey(0x46); break;
      case 'task_manager': _tripleKey(0x11, 0x10, 0x1B); break;
      case 'screenshot_save': _comboKey(0x5B, 0x2C); break;
    }
  }

  Future<void> runPcMacro(String macro) async {
    if (!Platform.isWindows) return;
    switch (macro) {
      case 'privacy_mode':
        performShortcut('win_d');
        mediaAction('vol_mute');
        break;
      case 'break_mode':
        mediaAction('play_pause');
        await Future.delayed(const Duration(milliseconds: 120));
        await powerAction('lock');
        break;
      case 'study_mode':
        mediaAction('vol_mute');
        performShortcut('win_m');
        break;
      case 'cinema_mode':
        performShortcut('fullscreen');
        break;
    }
  }

  void _comboKey(int modVk, int keyVk) {
    _keybdEvent!(modVk, 0, 0, 0);
    _keybdEvent!(keyVk, 0, 0, 0);
    _keybdEvent!(keyVk, 0, _keyEventKeyUp, 0);
    _keybdEvent!(modVk, 0, _keyEventKeyUp, 0);
  }

  void _tripleKey(int mod1, int mod2, int keyVk) {
    _keybdEvent!(mod1, 0, 0, 0);
    _keybdEvent!(mod2, 0, 0, 0);
    _keybdEvent!(keyVk, 0, 0, 0);
    _keybdEvent!(keyVk, 0, _keyEventKeyUp, 0);
    _keybdEvent!(mod2, 0, _keyEventKeyUp, 0);
    _keybdEvent!(mod1, 0, _keyEventKeyUp, 0);
  }

  void mediaAction(String action) {
    switch (action) {
      case 'vol_up': tapVirtualKey(0xAF); break;
      case 'vol_down': tapVirtualKey(0xAE); break;
      case 'vol_mute': tapVirtualKey(0xAD); break;
      case 'play_pause': tapVirtualKey(0xB3); break;
      case 'next': tapVirtualKey(0xB0); break;
      case 'prev': tapVirtualKey(0xB1); break;
    }
  }

  Future<void> openUrl(String url) async {
    if (!Platform.isWindows) return;
    final trimmed = url.trim();
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https') ||
        parsed.host.isEmpty) {
      return;
    }
    final safeB64 = base64Encode(utf8.encode(parsed.toString()));
    try {
      await Process.run('powershell', [
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-Command',
        '\$u = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String("$safeB64")); Start-Process -FilePath \$u',
      ]);
    } catch (_) {}
  }

  Future<void> typeText(String text) async {
    if (!Platform.isWindows || text.isEmpty) return;
    try {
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
    } catch (_) {}
  }

  Future<void> powerAction(String action, {int delaySeconds = 10}) async {
    if (!Platform.isWindows) return;
    switch (action) {
      case 'lock':
        _lockWorkStation?.call();
        break;
      case 'sleep':
        await Process.run('rundll32.exe', ['powrprof.dll,SetSuspendState', '0,1,0']);
        break;
      case 'shutdown':
        await Process.run('shutdown', ['/s', '/t', '$delaySeconds']);
        break;
      case 'cancel_shutdown':
        await Process.run('shutdown', ['/a']);
        break;
    }
  }

  Future<String?> saveFileToPc(String fileName, Uint8List bytes,
      {String subFolder = 'Downloads\\WaslLink'}) async {
    try {
      final home = Platform.environment['USERPROFILE'] ?? '.';
      final dir = Directory('$home\\$subFolder');
      if (!await dir.exists()) await dir.create(recursive: true);
      final rawBase = fileName.split(RegExp(r'[/\\]')).last;
      final safe = rawBase
          .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
          .replaceAll('..', '_')
          .trim();
      final finalName = safe.isEmpty ? 'received_file.bin' : safe;
      final file = File('${dir.path}\\$finalName');
      await file.writeAsBytes(bytes);
      return file.path;
    } catch (_) {
      return null;
    }
  }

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

  Future<void> speakText(String text) async {
    if (!Platform.isWindows || text.trim().isEmpty) return;
    final b64 = base64Encode(utf8.encode(text.trim()));
    final script =
        'Add-Type -AssemblyName System.Speech; '
        '\$s = New-Object System.Speech.Synthesis.SpeechSynthesizer; '
        '\$s.Volume = 100; '
        '\$t = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String("$b64")); '
        '\$s.Speak(\$t); '
        '\$s.Dispose()';
    try {
      await Process.run('powershell', ['-NoProfile', '-WindowStyle', 'Hidden', '-Command', script]);
    } catch (_) {}
  }

  String getWaslDownloadsDir() {
    final home = Platform.environment['USERPROFILE'] ?? '.';
    return '$home\\Downloads\\WaslLink';
  }

  Future<String?> prepareIncomingFilePath(String fileName) async {
    try {
      final dir = Directory(getWaslDownloadsDir());
      if (!await dir.exists()) await dir.create(recursive: true);
      final rawBase = fileName.split(RegExp(r'[/\\]')).last;
      final safe = rawBase
          .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
          .replaceAll('..', '_')
          .trim();
      final finalName = safe.isEmpty ? 'received_${DateTime.now().millisecondsSinceEpoch}.bin' : safe;
      return '${dir.path}\\$finalName';
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> pickLocalFiles() async {
    if (!Platform.isWindows) return [];
    try {
      const script = r"""
Add-Type -AssemblyName System.Windows.Forms
$f = New-Object System.Windows.Forms.OpenFileDialog
$f.Multiselect = $true
$f.Title = 'اختر ملفاً أو عدة ملفات للإرسال عبر وصل لينك'
if ($f.ShowDialog() -eq 'OK') {
  [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
  $f.FileNames | ForEach-Object { Write-Output $_ }
}
""";
      final res = await Process.run('powershell', ['-NoProfile', '-STA', '-Command', script]);
      final lines = res.stdout.toString().split(RegExp(r'\r?\n')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      final out = <Map<String, dynamic>>[];
      for (final p in lines) {
        final f = File(p);
        if (await f.exists()) {
          final st = await f.stat();
          out.add({
            'name': p.split(RegExp(r'[/\\]')).last,
            'path': p,
            'size': st.size,
          });
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> listPcFiles({String folder = 'received'}) async {
    final home = Platform.environment['USERPROFILE'] ?? '.';
    final targetPath = switch (folder) {
      'downloads' => '$home\\Downloads',
      'desktop' => '$home\\Desktop',
      'documents' => '$home\\Documents',
      'pictures' => '$home\\Pictures',
      _ => getWaslDownloadsDir(),
    };
    final dir = Directory(targetPath);
    if (!await dir.exists()) {
      if (folder == 'received') await dir.create(recursive: true);
      return [];
    }
    final list = <Map<String, dynamic>>[];
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          final st = await entity.stat();
          final name = entity.path.split(RegExp(r'[/\\]')).last;
          list.add({
            'name': name,
            'path': entity.path,
            'size': st.size,
            'modifiedMs': st.modified.millisecondsSinceEpoch,
          });
        }
      }
      list.sort((a, b) => ((b['modifiedMs'] as int?) ?? 0).compareTo((a['modifiedMs'] as int?) ?? 0));
    } catch (_) {}
    return list.take(120).toList();
  }

  Future<bool> openLocalFile(String path) async {
    if (!Platform.isWindows || path.trim().isEmpty) return false;
    try {
      final f = File(path);
      if (!await f.exists()) return false;
      final b64 = base64Encode(utf8.encode(f.path));
      await Process.run('powershell', [
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-Command',
        '\$p = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String("$b64")); Start-Process -FilePath \$p',
      ]);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openFolder(String folderPath) async {
    if (!Platform.isWindows) return false;
    try {
      final dir = Directory(folderPath);
      if (!await dir.exists()) await dir.create(recursive: true);
      await Process.run('explorer', [dir.path]);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteReceivedFile(String path) async {
    try {
      final root = Directory(getWaslDownloadsDir()).absolute.path.toLowerCase();
      final f = File(path).absolute;
      if (!f.path.toLowerCase().startsWith(root)) return false;
      if (await f.exists()) {
        await f.delete();
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<Map<String, dynamic>> getPcDiagnostics() async {
    if (!Platform.isWindows) return {};
    try {
      const script = r"""
$os = Get-CimInstance Win32_OperatingSystem
$totalRam = [math]::Round($os.TotalVisibleMemorySize / 1024)
$freeRam = [math]::Round($os.FreePhysicalMemory / 1024)
$ramPct = if ($totalRam -gt 0) { [math]::Round((($totalRam - $freeRam) / $totalRam) * 100) } else { 0 }
$disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
$diskTotal = [math]::Round($disk.Size / 1GB, 1)
$diskFree = [math]::Round($disk.FreeSpace / 1GB, 1)
$diskPct = if ($disk.Size -gt 0) { [math]::Round((($disk.Size - $disk.FreeSpace) / $disk.Size) * 100) } else { 0 }
$up = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalMinutes)
"$ramPct|$totalRam|$diskPct|$diskFree|$diskTotal|$up|$env:COMPUTERNAME"
""";
      final res = await Process.run('powershell', ['-NoProfile', '-WindowStyle', 'Hidden', '-Command', script]);
      final parts = res.stdout.toString().trim().split('|');
      if (parts.length >= 7) {
        return {
          'ramPercent': int.tryParse(parts[0]) ?? 0,
          'ramTotalMb': int.tryParse(parts[1]) ?? 0,
          'diskPercent': int.tryParse(parts[2]) ?? 0,
          'diskFreeGb': double.tryParse(parts[3]) ?? 0,
          'diskTotalGb': double.tryParse(parts[4]) ?? 0,
          'uptimeMin': int.tryParse(parts[5]) ?? 0,
          'hostName': parts[6],
        };
      }
    } catch (_) {}
    return {};
  }

  Future<void> launchPcQuickApp(String appKey) async {
    if (!Platform.isWindows) return;
    try {
      switch (appKey) {
        case 'explorer':
          await Process.run('explorer', []);
          break;
        case 'downloads':
          await openFolder(getWaslDownloadsDir());
          break;
        case 'notepad':
          await Process.start('notepad', []);
          break;
        case 'calc':
          await Process.start('calc', []);
          break;
        case 'chrome':
          await Process.run('cmd', ['/c', 'start', '', 'chrome']);
          break;
        case 'edge':
          await Process.run('cmd', ['/c', 'start', '', 'msedge']);
          break;
        case 'settings':
          await Process.run('cmd', ['/c', 'start', '', 'ms-settings:']);
          break;
      }
    } catch (_) {}
  }
}
