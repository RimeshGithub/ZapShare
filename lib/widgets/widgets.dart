import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import '../models/models.dart';
import '../services/media_thumbs.dart';
import '../state/app_state.dart';
import 'ui.dart';

/// Format badge for document-like files: coloured tile with the extension (PDF, DOCX, XLSX, PPTX, ZIP ...).
class DocStyle {
  final String label;
  final Color color;
  const DocStyle(this.label, this.color);
}

const _pdfRed = Color(0xFFE53935);
const _wordBlue = Color(0xFF2B579A);
const _excelGreen = Color(0xFF217346);
const _pptOrange = Color(0xFFD24726);
const _textGrey = Color(0xFF607D8B);
const _bookPurple = Color(0xFF7E57C2);
const _archiveAmber = Color(0xFFF59E0B);

const _docColors = <String, Color>{
  'pdf': _pdfRed,
  'doc': _wordBlue, 'docx': _wordBlue, 'odt': _wordBlue, 'rtf': _wordBlue, 'wps': _wordBlue,
  'xls': _excelGreen, 'xlsx': _excelGreen, 'ods': _excelGreen, 'csv': _excelGreen,
  'ppt': _pptOrange, 'pptx': _pptOrange, 'odp': _pptOrange,
  'txt': _textGrey, 'md': _textGrey, 'log': _textGrey,
  'epub': _bookPurple, 'mobi': _bookPurple, 'azw': _bookPurple, 'azw3': _bookPurple, 'djvu': _bookPurple, 'fb2': _bookPurple,
  'chm': _bookPurple, 'umd': _bookPurple, 'ebk': _bookPurple,
  'zip': _archiveAmber, 'rar': _archiveAmber, '7z': _archiveAmber, 'tar': _archiveAmber, 'gz': _archiveAmber,
  'bz2': _archiveAmber, 'iso': _archiveAmber,
};

/// null for files that are not documents / e-books / archives (they keep the normal category icon).
DocStyle? docStyleOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return null;
  final ext = name.substring(dot + 1).toLowerCase();
  final c = _docColors[ext];
  return c == null ? null : DocStyle(ext.toUpperCase(), c);
}

class DocBadge extends StatelessWidget {
  final DocStyle style;
  final double size;
  const DocBadge(this.style, {super.key, required this.size});
  @override
  Widget build(BuildContext context) {
    final w = size * 0.74;
    return Container(
      width: w, height: w,
      padding: EdgeInsets.symmetric(horizontal: w * 0.08),
      decoration: BoxDecoration(color: style.color, borderRadius: BorderRadius.circular(w * 0.22)),
      alignment: Alignment.center,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(style.label, maxLines: 1, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: w * 0.36, letterSpacing: 0.2, height: 1)),
      ),
    );
  }
}

class FileThumb extends StatefulWidget {
  final String name, path;
  final bool allowImage;
  final double size;
  const FileThumb({super.key, required this.name, required this.path, this.allowImage = true, this.size = 48});
  @override
  State<FileThumb> createState() => _FileThumbState();
}

class _FileThumbState extends State<FileThumb> {
  Future<Uint8List?>? _media;

  /// Program icon: the real app icon of an .apk (Android) or of an .exe (Windows).
  bool get _isAppIcon {
    final n = widget.name.toLowerCase();
    return (Platform.isAndroid && n.endsWith('.apk')) || (Platform.isWindows && n.endsWith('.exe'));
  }

  bool get _wantsMedia {
    final c = categorize(widget.name);
    if (!widget.allowImage || widget.path.isEmpty) return false;
    if (_isAppIcon) return true;
    return (c == FileCategory.video || c == FileCategory.audio) && MediaThumbs.supported;
  }

  void _resolve([int attempt = 0]) {
    final c = categorize(widget.name);
    if (!(_wantsMedia && File(widget.path).existsSync())) {
      _media = null;
      return;
    }
    final f = MediaThumbs.get(widget.path,
        video: c == FileCategory.video, appIcon: _isAppIcon, size: (widget.size * 3).round().clamp(96, 320));
    _media = f;
    // A file that was only just received can still be locked / unindexed: retry a couple of times.
    f.then((v) {
      if (v != null || attempt >= 2 || !mounted || !identical(_media, f)) return;
      try {
        if (DateTime.now().difference(File(widget.path).lastModifiedSync()).inMinutes >= 2) return;
      } catch (_) {
        return;
      }
      Future.delayed(Duration(milliseconds: 1500 * (attempt + 1)), () {
        if (mounted && identical(_media, f)) setState(() => _resolve(attempt + 1));
      });
    });
  }

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(FileThumb old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path || old.name != widget.name || old.allowImage != widget.allowImage) _resolve();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final cat = categorize(widget.name);
    final doc = docStyleOf(widget.name);
    final Color tint = doc?.color ?? cat.color;
    final Widget icon = doc != null ? DocBadge(doc, size: size) : Icon(cat.icon, color: cat.color, size: size * 0.48);
    Widget child = icon;
    if (cat == FileCategory.image && widget.allowImage && widget.path.isNotEmpty && File(widget.path).existsSync()) {
      child = Image.file(File(widget.path), fit: BoxFit.cover, width: size, height: size, cacheWidth: 120,
          errorBuilder: (_, __, ___) => icon);
    } else if (_media != null) {
      child = FutureBuilder<Uint8List?>(
        future: _media,
        builder: (_, snap) {
          final bytes = snap.data;
          if (bytes == null) return icon; // loading, or no frame / cover art / app icon
          if (_isAppIcon) {
            return Padding(
              padding: EdgeInsets.all(size * 0.1),
              child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, __, ___) => icon),
            );
          }
          return Stack(fit: StackFit.expand, children: [
            Image.memory(bytes, fit: BoxFit.cover, width: size, height: size, gaplessPlayback: true,
                cacheWidth: (size * 3).round(), errorBuilder: (_, __, ___) => icon),
            if (cat == FileCategory.video)
              Center(
                child: Container(
                  width: size * 0.42, height: size * 0.42,
                  decoration: const BoxDecoration(color: Color(0x99000000), shape: BoxShape.circle),
                  child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: size * 0.3),
                ),
              ),
          ]);
        },
      );
    }
    return Container(
      width: size, height: size, clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: tint.withOpacity(0.12), borderRadius: BorderRadius.circular(size * 0.3)),
      alignment: Alignment.center,
      child: child,
    );
  }
}

class TransferCard extends StatelessWidget {
  final TransferItem item;
  final AppState app;
  const TransferCard({super.key, required this.item, required this.app});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: item,
      builder: (_, __) {
        final st = item.status;
        final color = st == TStatus.failed
            ? cs.error
            : st == TStatus.done
                ? Brand.success
                : st == TStatus.paused || st == TStatus.cancelled
                    ? cs.onSurfaceVariant
                    : cs.primary;
        final target = item.progress.clamp(0.0, 1.0).toDouble();
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(Brand.radius),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              FileThumb(name: item.name, path: item.path, allowImage: item.outgoing || st == TStatus.done),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall),
                  const SizedBox(height: 2),
                  Row(children: [
                    Icon(item.outgoing ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 13, color: cs.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(item.outgoing ? 'To ${item.peerName}' : 'From ${item.peerName}',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    ),
                  ]),
                ]),
              ),
              _actions(),
            ]),
            const SizedBox(height: 14),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: target),
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOutCubic,
              builder: (_, v, __) => ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: st == TStatus.waiting ? null : v,
                  minHeight: 6,
                  color: color,
                  backgroundColor: color.withOpacity(0.14),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: Text('${(item.progress * 100).toStringAsFixed(0)}%  \u2022  ${fmtBytes(item.transferred)} / ${fmtBytes(item.size)}',
                    style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ),
              StatusPill(_status(), color: color),
            ]),
            if (st == TStatus.active)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('${fmtSpeed(item.speed)}  \u2022  ${fmtBytes(item.size - item.transferred)} left  \u2022  ${fmtDur(item.eta)} remaining',
                    style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ),
            if (st == TStatus.failed && item.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(item.error!, style: t.bodySmall?.copyWith(color: cs.error)),
              ),
          ]),
        );
      },
    );
  }

  String _status() => switch (item.status) {
        TStatus.waiting => item.reconnecting ? 'Reconnecting\u2026' : 'Waiting\u2026',
        TStatus.active => 'Transferring',
        TStatus.paused => 'Paused',
        TStatus.done => 'Done',
        TStatus.failed => 'Failed',
        TStatus.cancelled => 'Cancelled',
      };

  Widget _actions() {
    final b = <Widget>[];
    if (item.status == TStatus.active) {
      b.add(IconButton(tooltip: 'Pause', icon: const Icon(Icons.pause_rounded), onPressed: item.pause));
    }
    if (item.status == TStatus.paused) {
      b.add(IconButton(tooltip: 'Resume', icon: const Icon(Icons.play_arrow_rounded), onPressed: item.resume));
    }
    if (item.running) {
      b.add(IconButton(tooltip: 'Cancel', icon: const Icon(Icons.close_rounded), onPressed: () => app.cancelItem(item)));
    }
    if ((item.status == TStatus.failed || item.status == TStatus.cancelled) && item.outgoing) {
      b.add(IconButton(tooltip: 'Retry', icon: const Icon(Icons.refresh_rounded), onPressed: () => app.transfer.retry(item)));
    }
    return Row(mainAxisSize: MainAxisSize.min, children: b);
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String text;
  const EmptyState(this.icon, this.text, {super.key});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 84, height: 84,
            decoration: BoxDecoration(color: cs.primary.withOpacity(0.10), shape: BoxShape.circle),
            child: Icon(icon, size: 38, color: cs.primary),
          ),
          const SizedBox(height: 16),
          Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}
