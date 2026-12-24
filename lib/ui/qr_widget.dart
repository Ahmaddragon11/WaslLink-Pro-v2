import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

/// رابط وبارسر اتصال QR الموحّد بين جميع الأجهزة (PC / Phone / TV)
class WaslQrCodec {
  static String buildUri({
    required String ip,
    required String pin,
    required String role,
    required String name,
  }) {
    return Uri(
      scheme: 'wasllink',
      host: 'connect',
      queryParameters: {
        'ip': ip.trim(),
        'pin': pin.trim(),
        'role': role.trim(),
        'name': name.trim(),
      },
    ).toString();
  }

  static ({String ip, String pin, String role, String name})? parseUri(String raw) {
    final trimmed = raw.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'wasllink' || uri.host != 'connect') {
      return null;
    }
    final ip = uri.queryParameters['ip']?.trim() ?? '';
    final pin = uri.queryParameters['pin']?.trim() ?? '';
    if (ip.isEmpty || pin.isEmpty) return null;
    return (
      ip: ip,
      pin: pin,
      role: uri.queryParameters['role']?.trim() ?? 'phone',
      name: uri.queryParameters['name']?.trim() ?? 'جهاز وصل لينك',
    );
  }
}

/// مولّد QR Code قياسي (ISO/IEC 18004 Byte Mode, ECC Level L, Versions 1..6) بلغة Dart صافية بدون أي مكتبات خارجية
class PureQrEncoder {
  // Version specs for ECC-L: [totalCodewords, eccPerBlock, alignmentCenters]
  static const List<({int ver, int dataCap, int eccLen, List<int> align})> _specs = [
    (ver: 1, dataCap: 19, eccLen: 7, align: []),
    (ver: 2, dataCap: 34, eccLen: 10, align: [6, 18]),
    (ver: 3, dataCap: 55, eccLen: 15, align: [6, 22]),
    (ver: 4, dataCap: 80, eccLen: 20, align: [6, 26]),
    (ver: 5, dataCap: 108, eccLen: 26, align: [6, 30]),
    (ver: 6, dataCap: 136, eccLen: 18, align: [6, 34]), // 2 blocks of 68 data + 18 ecc
  ];

  static final List<int> _gfExp = List<int>.filled(512, 0);
  static final List<int> _gfLog = List<int>.filled(256, 0);
  static bool _gfReady = false;

  static void _initGf() {
    if (_gfReady) return;
    var x = 1;
    for (var i = 0; i < 255; i++) {
      _gfExp[i] = x;
      _gfLog[x] = i;
      x <<= 1;
      if ((x & 0x100) != 0) x ^= 0x11D;
    }
    for (var i = 255; i < 512; i++) {
      _gfExp[i] = _gfExp[i - 255];
    }
    _gfReady = true;
  }

  static int _gfMul(int a, int b) => (a == 0 || b == 0) ? 0 : _gfExp[_gfLog[a] + _gfLog[b]];

  static List<int> _rsCompute(List<int> data, int eccLen) {
    _initGf();
    var gen = <int>[1];
    for (var i = 0; i < eccLen; i++) {
      final next = List<int>.filled(gen.length + 1, 0);
      final factor = _gfExp[i];
      for (var j = 0; j < gen.length; j++) {
        next[j] ^= gen[j];
        next[j + 1] ^= _gfMul(gen[j], factor);
      }
      gen = next;
    }
    final rem = List<int>.filled(eccLen, 0);
    for (final b in data) {
      final factor = b ^ rem[0];
      for (var j = 0; j < eccLen - 1; j++) {
        rem[j] = rem[j + 1] ^ _gfMul(gen[j + 1], factor);
      }
      rem[eccLen - 1] = _gfMul(gen[eccLen], factor);
    }
    return rem;
  }

  static List<List<bool>> encode(String text) {
    final bytes = Uint8List.fromList(utf8.encode(text));
    final spec = _specs.firstWhere(
      (s) => bytes.length + 3 <= s.dataCap,
      orElse: () => _specs.last,
    );
    final payload = bytes.length + 3 <= spec.dataCap
        ? bytes
        : bytes.sublist(0, spec.dataCap - 3);

    // Build bit stream: Byte Mode (0100) + 8-bit length + bytes + terminator + padding
    final bits = <int>[];
    void pushBits(int val, int len) {
      for (var i = len - 1; i >= 0; i--) {
        bits.add((val >> i) & 1);
      }
    }

    pushBits(0x4, 4);
    pushBits(payload.length, 8);
    for (final b in payload) {
      pushBits(b, 8);
    }
    final capBits = spec.dataCap * 8;
    for (var i = 0; i < 4 && bits.length < capBits; i++) {
      bits.add(0);
    }
    while (bits.length % 8 != 0) {
      bits.add(0);
    }
    final dataCw = <int>[];
    for (var i = 0; i < bits.length; i += 8) {
      var v = 0;
      for (var j = 0; j < 8; j++) {
        v = (v << 1) | bits[i + j];
      }
      dataCw.add(v);
    }
    var padIdx = 0;
    while (dataCw.length < spec.dataCap) {
      dataCw.add(padIdx.isEven ? 0xEC : 0x11);
      padIdx++;
    }

    // Compute Reed-Solomon ECC (Version 6 uses 2 interleaved blocks of 68 data + 18 ecc)
    final allCw = <int>[];
    if (spec.ver == 6) {
      final b1 = dataCw.sublist(0, 68);
      final b2 = dataCw.sublist(68, 136);
      final e1 = _rsCompute(b1, 18);
      final e2 = _rsCompute(b2, 18);
      for (var i = 0; i < 68; i++) {
        allCw.add(b1[i]);
        allCw.add(b2[i]);
      }
      for (var i = 0; i < 18; i++) {
        allCw.add(e1[i]);
        allCw.add(e2[i]);
      }
    } else {
      allCw.addAll(dataCw);
      allCw.addAll(_rsCompute(dataCw, spec.eccLen));
    }

    final size = spec.ver * 4 + 17;
    final mods = List.generate(size, (_) => List<bool>.filled(size, false));
    final isFunc = List.generate(size, (_) => List<bool>.filled(size, false));

    void setFunc(int x, int y, bool dark) {
      if (x >= 0 && y >= 0 && x < size && y < size) {
        mods[y][x] = dark;
        isFunc[y][x] = true;
      }
    }

    void drawFinder(int ox, int oy) {
      for (var dy = -1; dy <= 7; dy++) {
        for (var dx = -1; dx <= 7; dx++) {
          final x = ox + dx;
          final y = oy + dy;
          if (x < 0 || y < 0 || x >= size || y >= size) continue;
          final inOuter = dx >= 0 && dx <= 6 && dy >= 0 && dy <= 6;
          final dark = inOuter &&
              (dx == 0 || dx == 6 || dy == 0 || dy == 6 || (dx >= 2 && dx <= 4 && dy >= 2 && dy <= 4));
          setFunc(x, y, dark);
        }
      }
    }

    drawFinder(0, 0);
    drawFinder(size - 7, 0);
    drawFinder(0, size - 7);

    // Timing patterns
    for (var i = 8; i < size - 8; i++) {
      setFunc(i, 6, i.isEven);
      setFunc(6, i, i.isEven);
    }

    // Alignment patterns
    for (final ay in spec.align) {
      for (final ax in spec.align) {
        if (isFunc[ay][ax]) continue;
        for (var dy = -2; dy <= 2; dy++) {
          for (var dx = -2; dx <= 2; dx++) {
            final dark = dx.abs() == 2 || dy.abs() == 2 || (dx == 0 && dy == 0);
            setFunc(ax + dx, ay + dy, dark);
          }
        }
      }
    }

    // Reserve format info + dark module
    for (var i = 0; i <= 8; i++) {
      if (i != 6) {
        setFunc(8, i, false);
        setFunc(i, 8, false);
      }
    }
    for (var i = 0; i < 8; i++) {
      setFunc(size - 1 - i, 8, false);
      setFunc(8, size - 1 - i, false);
    }
    setFunc(8, size - 8, true);

    // Place data bits (Mask 0: (x + y) % 2 == 0)
    final flatBits = <int>[];
    for (final cw in allCw) {
      for (var b = 7; b >= 0; b--) {
        flatBits.add((cw >> b) & 1);
      }
    }
    var bitIdx = 0;
    var up = true;
    for (var right = size - 1; right >= 1; right -= 2) {
      if (right == 6) right = 5;
      for (var v = 0; v < size; v++) {
        final y = up ? (size - 1 - v) : v;
        for (var j = 0; j < 2; j++) {
          final x = right - j;
          if (!isFunc[y][x]) {
            var bit = bitIdx < flatBits.length ? flatBits[bitIdx++] == 1 : false;
            if ((x + y) % 2 == 0) bit = !bit;
            mods[y][x] = bit;
          }
        }
      }
      up = !up;
    }

    // Write Format Info for ECC-L (01) + Mask 0 (000) -> 0x77C4 (15 bits: 111011111000100)
    const int fmt = 0x77C4;
    for (var i = 0; i <= 5; i++) {
      mods[i][8] = ((fmt >> i) & 1) == 1;
    }
    mods[7][8] = ((fmt >> 6) & 1) == 1;
    mods[8][8] = ((fmt >> 7) & 1) == 1;
    mods[8][7] = ((fmt >> 8) & 1) == 1;
    for (var i = 9; i < 15; i++) {
      mods[8][14 - i] = ((fmt >> i) & 1) == 1;
    }
    for (var i = 0; i < 8; i++) {
      mods[8][size - 1 - i] = ((fmt >> i) & 1) == 1;
    }
    for (var i = 8; i < 15; i++) {
      mods[size - 15 + i][8] = ((fmt >> i) & 1) == 1;
    }
    mods[size - 8][8] = true;

    return mods;
  }
}

class WaslQrBox extends StatelessWidget {
  final String data;
  final double size;

  const WaslQrBox({super.key, required this.data, this.size = 148});

  @override
  Widget build(BuildContext context) {
    final matrix = PureQrEncoder.encode(data);
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: CustomPaint(painter: _QrPainter(matrix)),
    );
  }
}

class _QrPainter extends CustomPainter {
  final List<List<bool>> matrix;
  _QrPainter(this.matrix);

  @override
  void paint(Canvas canvas, Size size) {
    final n = matrix.length;
    if (n == 0) return;
    final cell = size.width / n;
    final paint = Paint()..color = const Color(0xFF090D16);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (matrix[y][x]) {
          canvas.drawRect(
            Rect.fromLTWH(x * cell, y * cell, cell + 0.35, cell + 0.35),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) => oldDelegate.matrix != matrix;
}
