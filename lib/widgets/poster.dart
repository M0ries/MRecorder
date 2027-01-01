import 'dart:io';

import 'package:flutter/material.dart';

import '../data/content_cache.dart';

class Poster extends StatelessWidget {
  const Poster({
    super.key,
    required this.url,
    required this.width,
    required this.height,
  });

  final String url;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final targetCacheWidth = (width * dpr).round();
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: SizedBox(
        width: width,
        height: height,
        child: url.isEmpty
            ? ColoredBox(
                color: const Color(0xFFE7EBF5),
                child: Icon(
                  Icons.movie_outlined,
                  size: 32,
                  color: Colors.blueGrey.shade300,
                ),
              )
            : FutureBuilder<File?>(
                future: ContentCache.instance.cover(url),
                builder: (context, snapshot) => snapshot.data == null
                    ? const ColoredBox(
                        color: Color(0xFFE7EBF5),
                        child: Icon(Icons.movie_outlined),
                      )
                    : Image.file(
                        snapshot.data!,
                        cacheWidth: targetCacheWidth > 0
                            ? targetCacheWidth
                            : null,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const ColoredBox(
                          color: Color(0xFFE7EBF5),
                          child: Icon(Icons.movie_outlined),
                        ),
                      ),
              ),
      ),
    );
  }
}
