import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// Reads newline-terminated JSON headers and raw byte chunks from one socket.
/// Pulling (instead of listening) gives natural TCP back-pressure, which is
/// what makes pause/resume and constant-memory streaming work.
class SocketReader {
  final StreamIterator<Uint8List> _it;
  Uint8List _buf = Uint8List(0);
  int _pos = 0;
  SocketReader(Stream<Uint8List> s) : _it = StreamIterator(s);

  Future<bool> _fill() async {
    if (!await _it.moveNext()) return false;
    _buf = _it.current;
    _pos = 0;
    return true;
  }

  Future<String> readLine() async {
    final out = BytesBuilder(copy: false);
    while (true) {
      if (_pos >= _buf.length && !await _fill()) throw 'Connection closed';
      final b = _buf[_pos++];
      if (b == 10) break;
      out.addByte(b);
    }
    return utf8.decode(out.takeBytes());
  }

  Future<Uint8List?> readChunk(int max) async {
    if (_pos >= _buf.length && !await _fill()) return null;
    final end = min(_buf.length, _pos + max);
    final v = Uint8List.sublistView(_buf, _pos, end);
    _pos = end;
    return v;
  }
}
