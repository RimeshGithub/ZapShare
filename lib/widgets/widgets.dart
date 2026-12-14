import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import '../models/models.dart';
import '../services/media_thumbs.dart';
import '../state/app_state.dart';
import 'ui.dart';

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

  bool get _wantsMedia {
    final c = categorize(widget.name);
    return (c == FileCategory.video || c == FileCategory.audio) &&
        widget.allowImage &&
        widget.path.isNotEmpty &&
        MediaThumbs.supported;
  }

  void _resolve() {
    _media = _wantsMedia && File(widget.path).existsSync()
        ? MediaThumbs.get(widget.path, video: categorize(widget.name) == FileCategory.video, size: (widget.size * 3).round().clamp(96, 320))
        : null;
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
    final icon = Icon(cat.icon, color: cat.color, size: size * 0.48);
    Widget child = icon;
    if (cat == FileCategory.image && widget.allowImage && widget.path.isNotEmpty && File(widget.path).existsSync()) {
      child = Image.file(File(widget.path), fit: BoxFit.cover, width: size, height: size, cacheWidth: 120,
          errorBuilder: (_, __, ___) => icon);
    } else if (_media != null) {
      child = FutureBuilder<Uint8List?>(
        future: _media,
        builder: (_, snap) {
          final bytes = snap.data;
          if (bytes == null) return icon; // loading, or no frame / no cover art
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
      decoration: BoxDecoration(color: cat.color.withOpacity(0.12), borderRadius: BorderRadius.circular(size * 0.3)),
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
