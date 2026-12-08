import 'dart:io';

import 'package:flutter/material.dart';

/// Renders a thumbnail from bundled asset, local file, or http(s) URL.
class MediaThumb extends StatelessWidget {
  const MediaThumb({
    super.key,
    required this.path,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.error,
  });

  final String path;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget? error;

  static bool isNetwork(String path) =>
      path.startsWith('http://') || path.startsWith('https://');

  static bool isAsset(String path) => path.startsWith('assets/');

  @override
  Widget build(BuildContext context) {
    final fallback = error ??
        const ColoredBox(
          color: Colors.black26,
          child: Center(
            child: Icon(Icons.movie_filter_rounded, color: Colors.white54),
          ),
        );
    if (path.isEmpty) return fallback;
    if (isNetwork(path)) {
      return Image.network(
        path,
        fit: fit,
        width: width,
        height: height,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    if (isAsset(path)) {
      return Image.asset(
        path,
        fit: fit,
        width: width,
        height: height,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    return Image.file(
      File(path),
      fit: fit,
      width: width,
      height: height,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
