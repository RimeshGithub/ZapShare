import 'dart:io';

/// Deletes a file, retrying for a moment: on Windows a file that was only just shown / indexed / opened can be locked
/// for a short time ("file in use"). Returns null on success, or a short reason when it still could not be deleted.
Future<String?> deleteFileSafe(String path) async {
  Object? last;
  for (var i = 0; i < 8; i++) {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
      return null;
    } catch (e) {
      last = e;
      await Future.delayed(Duration(milliseconds: 200 * (i + 1)));
    }
  }
  final msg = '$last';
  if (msg.contains('being used') || msg.contains('errno = 32') || msg.contains('OS Error: The process cannot access')) {
    return 'it is open in another program (close the player / Explorer preview and try again)';
  }
  if (msg.contains('errno = 5') || msg.contains('Access is denied') || msg.contains('Permission denied')) {
    return 'permission denied';
  }
  return msg;
}
