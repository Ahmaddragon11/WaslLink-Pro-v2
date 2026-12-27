import 'dart:io';
import 'dart:typed_data';

import 'windows_controller.dart';

/// متحكم سطح مكتب شامل يعمل على Windows و Linux و macOS بواجهة موحدة
class DesktopController {
  final WindowsController _win = WindowsController();

  String get osName => Platform.operatingSystem;
  bool get isWindows => Platform.isWindows;
  bool get isLinux => Platform.isLinux;
  bool get isMacOS => Platform.isMacOS;

  String getWaslDownloadsDir() {
    if (Platform.isWindows) return _win.getWaslDownloadsDir();
    final home = Platform.environment['HOME'] ?? '.';
    return '$home${Platform.pathSeparator}Downloads${Platform.pathSeparator}WaslLink';
  }

  Future<String?> prepareIncomingFilePath(String fileName) async {
    if (Platform.isWindows) return _win.prepareIncomingFilePath(fileName);
    try {
      final dir = Directory(getWaslDownloadsDir());
      if (!await dir.exists()) await dir.create(recursive: true);
      final rawBase = fileName.split(RegExp(r'[/\\]')).last;
      final safe = rawBase.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').replaceAll('..', '_').trim();
      final finalName = safe.isEmpty ? 'received_${DateTime.now().millisecondsSinceEpoch}.bin' : safe;
      return '${dir.path}${Platform.pathSeparator}$finalName';
    } catch (_) {
      return null;
    }
  }

  void moveMouseRelative(int dx, int dy) {
    if (Platform.isWindows) {
      _win.moveMouseRelative(dx, dy);
    } else if (Platform.isLinux) {
      Process.run('xdotool', ['mousemove_relative', '--', '$dx', '$dy']).catchError((_) => ProcessResult(0, 1, '', ''));
    } else if (Platform.isMacOS) {
      // macOS optional cliclick fallback
      Process.run('cliclick', ['m:+$dx,+$dy']).catchError((_) => ProcessResult(0, 1, '', ''));
    }
  }

  void mouseButtonState(String button, bool down) {
    if (Platform.isWindows) {
      _win.mouseButtonState(button, down);
    } else if (Platform.isLinux) {
      final btn = button == 'right' ? '3' : '1';
      Process.run('xdotool', [down ? 'mousedown' : 'mouseup', btn]).catchError((_) => ProcessResult(0, 1, '', ''));
    }
  }

  void clickMouse(String button) {
    if (Platform.isWindows) {
      _win.clickMouse(button);
    } else if (Platform.isLinux) {
      final args = button == 'double'
          ? ['click', '--repeat', '2', '1']
          : ['click', button == 'right' ? '3' : '1'];
      Process.run('xdotool', args).catchError((_) => ProcessResult(0, 1, '', ''));
    }
  }

  void scrollMouse(int delta, {bool horizontal = false}) {
    if (Platform.isWindows) {
      _win.scrollMouse(delta, horizontal: horizontal);
    } else if (Platform.isLinux) {
      final btn = delta > 0 ? (horizontal ? '6' : '4') : (horizontal ? '7' : '5');
      Process.run('xdotool', ['click', '--repeat', '2', btn]).catchError((_) => ProcessResult(0, 1, '', ''));
    }
  }

  void performShortcut(String name) {
    if (Platform.isWindows) {
      _win.performShortcut(name);
      return;
    }
    if (Platform.isLinux) {
      final key = switch (name) {
        'copy' => 'ctrl+c',
        'paste' => 'ctrl+v',
        'undo' => 'ctrl+z',
        'alt_tab' => 'alt+Tab',
        'alt_f4' => 'alt+F4',
        'win_d' => 'super+d',
        _ => null,
      };
      if (key != null) {
        Process.run('xdotool', ['key', key]).catchError((_) => ProcessResult(0, 1, '', ''));
      }
    } else if (Platform.isMacOS) {
      final script = switch (name) {
        'copy' => 'tell application "System Events" to keystroke "c" using command down',
        'paste' => 'tell application "System Events" to keystroke "v" using command down',
        'undo' => 'tell application "System Events" to keystroke "z" using command down',
        _ => null,
      };
      if (script != null) {
        Process.run('osascript', ['-e', script]).catchError((_) => ProcessResult(0, 1, '', ''));
      }
    }
  }

  void mediaAction(String action) {
    if (Platform.isWindows) {
      _win.mediaAction(action);
      return;
    }
    if (Platform.isLinux) {
      switch (action) {
        case 'vol_up':
          Process.run('pactl', ['set-sink-volume', '@DEFAULT_SINK@', '+5%']).catchError((_) => ProcessResult(0, 1, '', ''));
          break;
        case 'vol_down':
          Process.run('pactl', ['set-sink-volume', '@DEFAULT_SINK@', '-5%']).catchError((_) => ProcessResult(0, 1, '', ''));
          break;
        case 'mute':
          Process.run('pactl', ['set-sink-mute', '@DEFAULT_SINK@', 'toggle']).catchError((_) => ProcessResult(0, 1, '', ''));
          break;
        case 'play_pause':
          Process.run('playerctl', ['play-pause']).catchError((_) => ProcessResult(0, 1, '', ''));
          break;
      }
    } else if (Platform.isMacOS) {
      final cmd = switch (action) {
        'vol_up' => 'set volume output volume ((output volume of (get volume settings)) + 6)',
        'vol_down' => 'set volume output volume ((output volume of (get volume settings)) - 6)',
        'mute' => 'set volume output muted (not (output muted of (get volume settings)))',
        _ => null,
      };
      if (cmd != null) {
        Process.run('osascript', ['-e', cmd]).catchError((_) => ProcessResult(0, 1, '', ''));
      }
    }
  }

  Future<void> runPcMacro(String macro) async {
    if (Platform.isWindows) {
      await _win.runPcMacro(macro);
      return;
    }
    if (macro == 'privacy_mode') {
      mediaAction('mute');
      performShortcut('win_d');
    } else if (macro == 'break_mode') {
      await powerAction('lock');
    } else if (macro == 'study_mode') {
      performShortcut('win_d');
    }
  }

  Future<void> openUrl(String url) async {
    if (Platform.isWindows) {
      await _win.openUrl(url);
      return;
    }
    final clean = url.trim();
    if (!clean.startsWith('http://') && !clean.startsWith('https://')) return;
    try {
      if (Platform.isMacOS) {
        await Process.run('open', [clean]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [clean]);
      }
    } catch (_) {}
  }

  Future<void> typeText(String text) async {
    if (Platform.isWindows) {
      await _win.typeText(text);
      return;
    }
    try {
      if (Platform.isLinux) {
        await Process.run('xdotool', ['type', '--delay', '12', text]);
      } else if (Platform.isMacOS) {
        final safe = text.replaceAll('"', '\\"');
        await Process.run('osascript', ['-e', 'tell application "System Events" to keystroke "$safe"']);
      }
    } catch (_) {}
  }

  Future<void> speakText(String text) async {
    if (Platform.isWindows) {
      await _win.speakText(text);
      return;
    }
    try {
      if (Platform.isMacOS) {
        await Process.run('say', [text]);
      } else if (Platform.isLinux) {
        await Process.run('espeak-ng', [text]);
      }
    } catch (_) {}
  }

  Future<void> powerAction(String action, {int delaySeconds = 10}) async {
    if (Platform.isWindows) {
      await _win.powerAction(action, delaySeconds: delaySeconds);
      return;
    }
    try {
      if (Platform.isLinux) {
        if (action == 'lock') await Process.run('loginctl', ['lock-session']);
        if (action == 'sleep') await Process.run('systemctl', ['suspend']);
        if (action == 'shutdown_timer') await Process.run('shutdown', ['-h', '+${(delaySeconds / 60).ceil()}']);
        if (action == 'cancel_shutdown') await Process.run('shutdown', ['-c']);
      } else if (Platform.isMacOS) {
        if (action == 'sleep') await Process.run('pmset', ['sleepnow']);
        if (action == 'lock') {
          await Process.run('osascript', ['-e', 'tell application "System Events" to keystroke "q" using {control down, command down}']);
        }
      }
    } catch (_) {}
  }

  Future<String?> saveFileToPc(String fileName, Uint8List bytes) async {
    if (Platform.isWindows) return _win.saveFileToPc(fileName, bytes);
    final path = await prepareIncomingFilePath(fileName);
    if (path == null) return null;
    try {
      final f = File(path);
      await f.writeAsBytes(bytes);
      return f.path;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> captureScreenJpeg({int quality = 50}) async {
    if (Platform.isWindows) return _win.captureScreenJpeg(quality: quality);
    try {
      final tmp = '${Directory.systemTemp.path}${Platform.pathSeparator}wasl_cap.jpg';
      if (Platform.isMacOS) {
        await Process.run('screencapture', ['-x', '-t', 'jpg', tmp]);
      } else if (Platform.isLinux) {
        await Process.run('scrot', ['-o', '-q', '$quality', tmp]);
      }
      final f = File(tmp);
      if (await f.exists()) {
        final bytes = await f.readAsBytes();
        await f.delete();
        return bytes;
      }
    } catch (_) {}
    return null;
  }

  Future<List<Map<String, dynamic>>> pickLocalFiles() async {
    if (Platform.isWindows) return _win.pickLocalFiles();
    try {
      if (Platform.isMacOS) {
        final res = await Process.run('osascript', ['-e', 'POSIX path of (choose file with prompt "اختر ملفاً للإرسال")']);
        final p = res.stdout.toString().trim();
        if (p.isNotEmpty && File(p).existsSync()) {
          final st = await File(p).stat();
          return [{'name': p.split('/').last, 'path': p, 'size': st.size}];
        }
      } else if (Platform.isLinux) {
        final res = await Process.run('zenity', ['--file-selection', '--multiple', '--separator=\n']);
        final lines = res.stdout.toString().split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty);
        final out = <Map<String, dynamic>>[];
        for (final p in lines) {
          final f = File(p);
          if (await f.exists()) {
            out.add({'name': p.split('/').last, 'path': p, 'size': (await f.stat()).size});
          }
        }
        return out;
      }
    } catch (_) {}
    return [];
  }

  Future<List<Map<String, dynamic>>> listPcFiles({String folder = 'received'}) async {
    if (Platform.isWindows) return _win.listPcFiles(folder: folder);
    final home = Platform.environment['HOME'] ?? '.';
    final target = switch (folder) {
      'downloads' => '$home/Downloads',
      'desktop' => '$home/Desktop',
      'documents' => '$home/Documents',
      'pictures' => '$home/Pictures',
      _ => getWaslDownloadsDir(),
    };
    final dir = Directory(target);
    if (!await dir.exists()) {
      if (folder == 'received') await dir.create(recursive: true);
      return [];
    }
    final list = <Map<String, dynamic>>[];
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          final st = await entity.stat();
          list.add({
            'name': entity.path.split(Platform.pathSeparator).last,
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
    if (Platform.isWindows) return _win.openLocalFile(path);
    try {
      if (Platform.isMacOS) await Process.run('open', [path]);
      if (Platform.isLinux) await Process.run('xdg-open', [path]);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openFolder(String folderPath) async {
    if (Platform.isWindows) return _win.openFolder(folderPath);
    final dir = Directory(folderPath);
    if (!await dir.exists()) await dir.create(recursive: true);
    return openLocalFile(dir.path);
  }

  Future<bool> deleteReceivedFile(String path) async {
    if (Platform.isWindows) return _win.deleteReceivedFile(path);
    try {
      final root = Directory(getWaslDownloadsDir()).absolute.path;
      final f = File(path).absolute;
      if (!f.path.startsWith(root)) return false;
      if (await f.exists()) {
        await f.delete();
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<Map<String, dynamic>> getPcDiagnostics() async {
    if (Platform.isWindows) return _win.getPcDiagnostics();
    try {
      return {
        'hostName': Platform.localHostname,
        'os': Platform.operatingSystem,
        'ramPercent': 0,
        'diskPercent': 0,
        'diskFreeGb': 0,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> launchPcQuickApp(String appKey) async {
    if (Platform.isWindows) {
      await _win.launchPcQuickApp(appKey);
      return;
    }
    if (appKey == 'downloads') {
      await openFolder(getWaslDownloadsDir());
    } else if (appKey == 'explorer') {
      await openFolder(Platform.environment['HOME'] ?? '.');
    } else if (appKey == 'chrome') {
      await Process.run(Platform.isMacOS ? 'open' : 'google-chrome', Platform.isMacOS ? ['-a', 'Google Chrome'] : []).catchError((_) => ProcessResult(0, 1, '', ''));
    }
  }
}
