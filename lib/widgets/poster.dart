import 'dart:io';

import 'package:flutter/material.dart';

import '../data/content_cache.dart';

class Poster extends StatelessWidget {
  const Poster({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    this.heroTag,
  });

  final String url;
  final double width;
  final double height;
  final Object? heroTag;

  Widget _placeholder(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Icon(
        Icons.movie_outlined,
        size: width >= 72 ? 30 : 22,
        color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final targetCacheWidth = (width * dpr).round();
    final placeholder = _placeholder(context);
    final clipped = ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: SizedBox(
        width: width,
        height: height,
        child: url.isEmpty
            ? placeholder
            : FutureBuilder<File?>(
                future: ContentCache.instance.cover(url),
                builder: (context, snapshot) => snapshot.data == null
                    ? placeholder
                    : Image.file(
                        snapshot.data!,
                        cacheWidth: targetCacheWidth > 0
                            ? targetCacheWidth
                            : null,
                        fit: BoxFit.cover,
                        frameBuilder:
                            (context, child, frame, wasSynchronouslyLoaded) {
                              if (wasSynchronouslyLoaded) return child;
                              return Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (frame == null) placeholder,
                                  AnimatedOpacity(
                                    opacity: frame == null ? 0.0 : 1.0,
                                    duration: const Duration(milliseconds: 180),
                                    curve: Curves.easeOut,
                                    child: child,
                                  ),
                                ],
                              );
                            },
                        errorBuilder: (_, _, _) => placeholder,
                      ),
              ),
      ),
    );
    if (heroTag == null) return clipped;
    return Hero(tag: heroTag!, child: clipped);
  }
}
