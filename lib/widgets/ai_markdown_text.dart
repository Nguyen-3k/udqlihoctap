import 'package:flutter/material.dart';

///Lightweight Markdown text renderer for ExamPilot AI Assistant bubbles.
///Supports **bold**, *italic*, headings (#/##/###), bullet/numbered lists, and paragraphs.
class AiMarkdownText extends StatelessWidget {
  final String data;
  final TextStyle? baseStyle;

  const AiMarkdownText({
    super.key,
    required this.data,
    this.baseStyle,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveStyle =
        baseStyle ??
        DefaultTextStyle.of(context).style.copyWith(fontSize: 13.5, height: 1.45);
    final lines = data.replaceAll('\r\n', '\n').split('\n');

    final widgets = <Widget>[];
    for (var idx = 0; idx < lines.length; idx++) {
      final line = lines[idx];
      final trimmed = line.trim();

      if (trimmed.isEmpty) {
        if (widgets.isNotEmpty) {
          widgets.add(const SizedBox(height: 6));
        }
        continue;
      }

      // Headings (#, ##, ###)
      final headingMatch = RegExp(r'^(#{1,3})\s+(.+)$').firstMatch(trimmed);
      if (headingMatch != null) {
        final level = headingMatch.group(1)!.length;
        final headingText = headingMatch.group(2)!;
        final headingStyle = effectiveStyle.copyWith(
          fontWeight: FontWeight.w700,
          fontSize: (effectiveStyle.fontSize ?? 13.5) + (4 - level),
        );
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 2),
            child: Text.rich(
              TextSpan(children: _parseInline(headingText, headingStyle)),
            ),
          ),
        );
        continue;
      }

      // Bullet lists (- , * , • )
      final bulletMatch = RegExp(r'^(?:[-*•])\s+(.+)$').firstMatch(trimmed);
      if (bulletMatch != null) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 2, bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('• ', style: effectiveStyle.copyWith(fontWeight: FontWeight.bold)),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: _parseInline(bulletMatch.group(1)!, effectiveStyle),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      // Numbered lists (1. , 2. )
      final numMatch = RegExp(r'^(\d+\.)\s+(.+)$').firstMatch(trimmed);
      if (numMatch != null) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 2, bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${numMatch.group(1)!} ',
                  style: effectiveStyle.copyWith(fontWeight: FontWeight.w600),
                ),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: _parseInline(numMatch.group(2)!, effectiveStyle),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      // Normal paragraph line
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Text.rich(
            TextSpan(children: _parseInline(trimmed, effectiveStyle)),
          ),
        ),
      );
    }

    if (widgets.isEmpty) {
      return Text(data, style: effectiveStyle);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: widgets,
    );
  }

  List<InlineSpan> _parseInline(String text, TextStyle base) {
    final spans = <InlineSpan>[];
    final tokenRegex = RegExp(r'(\*\*[^*]+\*\*|\*[^*]+\*|_[^_]+_)');
    var lastEnd = 0;

    for (final match in tokenRegex.allMatches(text)) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(text: text.substring(lastEnd, match.start), style: base));
      }
      final token = match.group(0)!;
      if (token.startsWith('**') && token.endsWith('**') && token.length > 4) {
        spans.add(
          TextSpan(
            text: token.substring(2, token.length - 2),
            style: base.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      } else if ((token.startsWith('*') && token.endsWith('*')) ||
          (token.startsWith('_') && token.endsWith('_'))) {
        spans.add(
          TextSpan(
            text: token.substring(1, token.length - 1),
            style: base.copyWith(fontStyle: FontStyle.italic),
          ),
        );
      }
      lastEnd = match.end;
    }

    if (lastEnd < text.length) {
      spans.add(TextSpan(text: text.substring(lastEnd), style: base));
    }

    return spans;
  }
}
