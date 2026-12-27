import 'package:flutter/material.dart';
import 'package:narra/app/theme/app_theme.dart';
import 'package:narra/app/theme/app_typography.dart';
import 'package:narra/features/reader/domain/text_segment.dart';

/// Displays a single extracted [TextSegment] in Read-Along mode with optional
/// page divider, active narration surface/accent bar, word-level highlight,
/// and bookmark indicator.
class ReaderSegmentTile extends StatelessWidget {
  const ReaderSegmentTile({
    super.key,
    required this.segment,
    required this.readerColors,
    required this.fontSize,
    required this.isActive,
    required this.isSpeaking,
    required this.isBookmarked,
    required this.showPageDivider,
    this.activeWordStart,
    this.activeWordEnd,
    required this.onTap,
    required this.onLongPress,
  });

  final TextSegment segment;
  final ReaderColors readerColors;
  final double fontSize;
  final bool isActive;
  final bool isSpeaking;
  final bool isBookmarked;
  final bool showPageDivider;
  final int? activeWordStart;
  final int? activeWordEnd;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final bool isFootnote = segment.isFootnote;
    final double effectiveFontSize = isFootnote
        ? (fontSize - 2.5).clamp(12.5, 26.0)
        : fontSize;
    final TextStyle baseTextStyle = AppTypography.readingBody(
      fontSize: effectiveFontSize,
      height: isFootnote ? 1.52 : 1.68,
      color: isFootnote && !isActive
          ? readerColors.secondaryText
          : readerColors.primaryText,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (showPageDivider && segment.pageNumber != null)
          _PageDividerHeader(
            pageNumber: segment.pageNumber!,
            readerColors: readerColors,
          ),
        Semantics(
          button: true,
          selected: isActive,
          label: _buildSemanticLabel(),
          child: Padding(
            padding: isFootnote
                ? const EdgeInsets.fromLTRB(20, 4, 16, 8)
                : const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                onLongPress: onLongPress,
                borderRadius: BorderRadius.circular(12),
                splashColor: readerColors.accent.withValues(alpha: 0.12),
                highlightColor: readerColors.accent.withValues(alpha: 0.08),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    color: isActive
                        ? readerColors.activeSegmentBackground
                        : (isFootnote
                              ? readerColors.surfaceBackground
                              : Colors.transparent),
                    borderRadius: BorderRadius.circular(12),
                    border: isFootnote
                        ? Border.all(
                            color: isActive
                                ? readerColors.activeSegmentBorder.withValues(
                                    alpha: 0.55,
                                  )
                                : readerColors.divider.withValues(alpha: 0.85),
                            width: 1,
                          )
                        : null,
                  ),
                  child: Stack(
                    children: <Widget>[
                      // Subtle left accent bar on active segment or footnote card
                      Positioned(
                        left: 0,
                        top: 8,
                        bottom: 8,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          width: isActive ? 3.5 : (isFootnote ? 2.5 : 0),
                          decoration: BoxDecoration(
                            color: isActive
                                ? readerColors.activeSegmentBorder
                                : (isFootnote
                                      ? readerColors.accent.withValues(
                                          alpha: 0.45,
                                        )
                                      : Colors.transparent),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          isActive || isFootnote ? 14 : 10,
                          isFootnote ? 9 : 10,
                          isBookmarked ? 28 : (isFootnote ? 12 : 10),
                          isFootnote ? 10 : 10,
                        ),
                        child: isFootnote
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      Icon(
                                        Icons.info_outline_rounded,
                                        size: 13.5,
                                        color: isActive
                                            ? readerColors.accent
                                            : readerColors.secondaryText,
                                      ),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: Text(
                                          'Catatan Kaki',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontFamily:
                                                AppTypography.uiFontFamily,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: 0.35,
                                            color: isActive
                                                ? readerColors.accent
                                                : readerColors.secondaryText,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  _buildHighlightedText(baseTextStyle),
                                ],
                              )
                            : _buildHighlightedText(baseTextStyle),
                      ),
                      if (isBookmarked)
                        Positioned(
                          top: 10,
                          right: 8,
                          child: Tooltip(
                            message: 'Ditandai bookmark',
                            child: Icon(
                              Icons.bookmark_rounded,
                              size: 16,
                              color: readerColors.accent,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHighlightedText(TextStyle baseStyle) {
    final String content = segment.content;
    final int? rawStart = activeWordStart;
    final int? rawEnd = activeWordEnd;

    if (!isActive || rawStart == null || rawEnd == null || content.isEmpty) {
      return Text(content, style: baseStyle);
    }

    final int safeStart = rawStart.clamp(0, content.length);
    final int safeEnd = rawEnd.clamp(safeStart, content.length);
    if (safeStart >= safeEnd) {
      return Text(content, style: baseStyle);
    }

    final TextStyle activeWordStyle = baseStyle.copyWith(
      backgroundColor: readerColors.accent.withValues(
        alpha: readerColors.brightness == Brightness.dark ? 0.34 : 0.24,
      ),
      color: readerColors.primaryText,
    );

    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: <InlineSpan>[
          if (safeStart > 0) TextSpan(text: content.substring(0, safeStart)),
          TextSpan(
            text: content.substring(safeStart, safeEnd),
            style: activeWordStyle,
          ),
          if (safeEnd < content.length)
            TextSpan(text: content.substring(safeEnd)),
        ],
      ),
    );
  }

  String _buildSemanticLabel() {
    final StringBuffer buffer = StringBuffer();
    if (segment.isFootnote) {
      buffer.write('Catatan kaki. ');
    }
    if (isSpeaking) {
      buffer.write('Sedang dibacakan. ');
    } else if (isActive) {
      buffer.write('Paragraf aktif. ');
    }
    if (isBookmarked) {
      buffer.write('Bookmark tersimpan. ');
    }
    buffer.write(segment.content);
    return buffer.toString();
  }
}

class _PageDividerHeader extends StatelessWidget {
  const _PageDividerHeader({
    required this.pageNumber,
    required this.readerColors,
  });

  final int pageNumber;
  final ReaderColors readerColors;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 18, 26, 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Divider(
              height: 1,
              thickness: 1,
              color: readerColors.divider.withValues(alpha: 0.7),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              'Halaman $pageNumber',
              style: TextStyle(
                fontFamily: AppTypography.uiFontFamily,
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                letterSpacing: 0.4,
                color: readerColors.secondaryText,
              ),
            ),
          ),
          Expanded(
            child: Divider(
              height: 1,
              thickness: 1,
              color: readerColors.divider.withValues(alpha: 0.7),
            ),
          ),
        ],
      ),
    );
  }
}
