import 'dart:io';

import 'package:flutter/material.dart';
import 'package:narra/app/theme/app_typography.dart';

/// Displays a book's local PNG thumbnail if available, falling back to a
/// refined editorial typographic placeholder.
class BookCoverWidget extends StatelessWidget {
  const BookCoverWidget({
    super.key,
    required this.title,
    this.author,
    this.coverPath,
    this.width,
    this.height,
    this.borderRadius = 12,
    this.showTypography = true,
  });

  final String title;
  final String? author;
  final String? coverPath;
  final double? width;
  final double? height;
  final double borderRadius;
  final bool showTypography;

  static const List<(Color, Color, Color)> _palettes = <(Color, Color, Color)>[
    (Color(0xFF1F1B3A), Color(0xFF392E6E), Color(0xFFA79BFF)),
    (Color(0xFF1A2936), Color(0xFF2B465E), Color(0xFF7EC8E3)),
    (Color(0xFF2D1E2F), Color(0xFF533352), Color(0xFFE69DB8)),
    (Color(0xFF1B2B26), Color(0xFF2E4D42), Color(0xFF8CD4B0)),
    (Color(0xFF2E241C), Color(0xFF543F2E), Color(0xFFE5B98A)),
    (Color(0xFF222533), Color(0xFF3C4259), Color(0xFFB5C0E0)),
  ];

  @override
  Widget build(BuildContext context) {
    final BorderRadius radius = BorderRadius.circular(borderRadius);
    final Widget placeholder = _buildPlaceholder();

    final String? path = coverPath;
    Widget content = placeholder;
    if (path != null && path.trim().isNotEmpty) {
      final File file = File(path);
      if (file.existsSync()) {
        content = Image.file(
          file,
          fit: BoxFit.cover,
          width: width,
          height: height,
          errorBuilder: (
            BuildContext context,
            Object error,
            StackTrace? stackTrace,
          ) => placeholder,
        );
      }
    }

    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: radius,
        child: content,
      ),
    );
  }

  Widget _buildPlaceholder() {
    final int index = title.hashCode.abs() % _palettes.length;
    final (Color start, Color end, Color accent) = _palettes[index];
    final String safeTitle = title.trim().isEmpty ? 'Untitled' : title.trim();
    final String? safeAuthor = author?.trim().isEmpty == true
        ? null
        : author?.trim();

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[start, end],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          // Subtle book spine crease
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: <Color>[
                    Colors.black.withValues(alpha: 0.32),
                    Colors.white.withValues(alpha: 0.08),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          // Decorative corner accent
          Positioned(
            top: -18,
            right: -18,
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent.withValues(alpha: 0.14),
              ),
            ),
          ),
          if (showTypography)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 22,
                    height: 3,
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: Text(
                      safeTitle,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppTypography.readingFontFamily,
                        fontFamilyFallback: AppTypography.readingFontFallback,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                        color: Color(0xFFF3F4F8),
                      ),
                    ),
                  ),
                  if (safeAuthor != null)
                    Text(
                      safeAuthor,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppTypography.uiFontFamily,
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        color: const Color(0xFFF3F4F8).withValues(alpha: 0.72),
                      ),
                    ),
                ],
              ),
            )
          else
            Center(
              child: Icon(
                Icons.menu_book_rounded,
                color: accent.withValues(alpha: 0.9),
                size: 24,
              ),
            ),
        ],
      ),
    );
  }
}
