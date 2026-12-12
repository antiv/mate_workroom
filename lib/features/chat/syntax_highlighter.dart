import 'package:material_ui/material_ui.dart';

/// Lightweight, fast, theme-aware syntax highlighter for Dart, Python, JS/TS,
/// Java/Kotlin, Shell, HTML, CSS, JSON, YAML, SQL, Go, Rust, Swift, and C/C++.
class SyntaxPalette {
  const SyntaxPalette({
    required this.plain,
    required this.keyword,
    required this.string,
    required this.comment,
    required this.number,
    required this.type,
    required this.annotation,
    required this.tag,
  });

  final Color plain;
  final Color keyword;
  final Color string;
  final Color comment;
  final Color number;
  final Color type;
  final Color annotation;
  final Color tag;

  static SyntaxPalette of(Brightness brightness) {
    if (brightness == Brightness.dark) {
      return const SyntaxPalette(
        plain: Color(0xFFECEFF2),
        keyword: Color(0xFFC792EA),
        string: Color(0xFF98C379),
        comment: Color(0xFF6E7781),
        number: Color(0xFFD19A66),
        type: Color(0xFF61AFEF),
        annotation: Color(0xFFE5C07B),
        tag: Color(0xFFE06C75),
      );
    }
    return const SyntaxPalette(
      plain: Color(0xFF2F241E),
      keyword: Color(0xFF8B2FC9),
      string: Color(0xFF2E7D32),
      comment: Color(0xFF8A817C),
      number: Color(0xFFB45309),
      type: Color(0xFF1D62C6),
      annotation: Color(0xFF9A6700),
      tag: Color(0xFFC62828),
    );
  }
}

class MateSyntaxHighlighter {
  static const Set<String> _commonKeywords = {
    'if',
    'else',
    'elif',
    'for',
    'while',
    'do',
    'switch',
    'case',
    'default',
    'break',
    'continue',
    'return',
    'try',
    'catch',
    'except',
    'finally',
    'throw',
    'raise',
    'import',
    'export',
    'from',
    'as',
    'package',
    'class',
    'struct',
    'enum',
    'interface',
    'extends',
    'implements',
    'with',
    'mixin',
    'abstract',
    'final',
    'const',
    'static',
    'void',
    'var',
    'let',
    'val',
    'def',
    'fn',
    'func',
    'function',
    'async',
    'await',
    'yield',
    'new',
    'this',
    'self',
    'super',
    'true',
    'false',
    'null',
    'nil',
    'None',
    'True',
    'False',
    'public',
    'private',
    'protected',
    'override',
    'late',
    'required',
    'in',
    'is',
    'not',
    'and',
    'or',
    'pass',
    'lambda',
    'echo',
    'then',
    'fi',
    'done',
    'esac',
    'local',
    'select',
    'where',
    'insert',
    'update',
    'delete',
    'create',
    'table',
    'join',
    'SELECT',
    'FROM',
    'WHERE',
    'INSERT',
    'UPDATE',
    'DELETE',
    'CREATE',
    'TABLE',
    'JOIN',
  };

  static final RegExp _tokenRegex = RegExp(
    r'(?://[^\n]*)|' // C/JS/Dart/Java/Go/Rust line comment
    r'(?:#[^\n]*)|' // Python/Shell/YAML line comment
    r'(?:/\*[\s\S]*?\*/)|' // Block comment
    r'(?:<!--[\s\S]*?-->)|' // HTML comment
    r'(?:"""[\s\S]*?"""|' "'''[\\s\\S]*?''')|" // Triple-quoted string
    r'(?:"(?:\\.|[^"\\\n])*")|' // Double-quoted string
    r"(?:'(?:\\.|[^'\\\n])*')|" // Single-quoted string
    r'(?:`(?:\\.|[^`\\])*`)|' // Template string
    r'(?:</?[A-Za-z][A-Za-z0-9\-]*)|' // HTML/XML tag
    r'(?:@[A-Za-z_][A-Za-z0-9_]*|\$[A-Za-z_][A-Za-z0-9_]*|\$\{[^}]*\})|' // Annotations / shell vars
    r'(?:\b0x[0-9a-fA-F]+\b|\b\d+(?:\.\d+)?\b)|' // Numbers
    r'(?:\b[A-Za-z_][A-Za-z0-9_]*\b)', // Identifiers & keywords
  );

  static TextSpan buildSpan({
    required String code,
    required String language,
    required TextStyle baseStyle,
    required Brightness brightness,
  }) {
    final palette = SyntaxPalette.of(brightness);
    final lang = language.toLowerCase();
    final hashIsComment = const {
      'py',
      'python',
      'sh',
      'bash',
      'zsh',
      'shell',
      'yaml',
      'yml',
      'toml',
      'ini',
      'env',
      'rb',
      'ruby',
    }.contains(lang);
    final isMarkup = const {'html', 'htm', 'xml', 'svg'}.contains(lang);

    final spans = <TextSpan>[];
    var cursor = 0;

    for (final match in _tokenRegex.allMatches(code)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: code.substring(cursor, match.start)));
      }
      final token = match.group(0)!;
      TextStyle? style;

      if (token.startsWith('//') ||
          token.startsWith('/*') ||
          token.startsWith('<!--') ||
          (hashIsComment && token.startsWith('#'))) {
        style = TextStyle(color: palette.comment, fontStyle: FontStyle.italic);
      } else if (token.startsWith('"') ||
          token.startsWith("'") ||
          token.startsWith('`')) {
        // Highlight JSON keys differently from string values.
        final after = match.end < code.length ? code.substring(match.end) : '';
        final isJsonKey =
            (lang == 'json' || lang == 'yaml' || lang == 'yml') &&
                after.trimLeft().startsWith(':');
        style = TextStyle(color: isJsonKey ? palette.type : palette.string);
      } else if (isMarkup && token.startsWith('<')) {
        style = TextStyle(color: palette.tag, fontWeight: FontWeight.w600);
      } else if (token.startsWith('@') || token.startsWith(r'$')) {
        style = TextStyle(color: palette.annotation);
      } else if (RegExp(r'^(?:0x[0-9a-fA-F]+|\d+(?:\.\d+)?)$').hasMatch(token)) {
        style = TextStyle(color: palette.number);
      } else if (_commonKeywords.contains(token)) {
        style = TextStyle(color: palette.keyword, fontWeight: FontWeight.w600);
      } else if (token.length > 1 &&
          token.codeUnitAt(0) >= 65 &&
          token.codeUnitAt(0) <= 90 &&
          RegExp(r'^[A-Z][A-Za-z0-9_]*$').hasMatch(token)) {
        style = TextStyle(color: palette.type);
      }

      spans.add(TextSpan(text: token, style: style));
      cursor = match.end;
    }

    if (cursor < code.length) {
      spans.add(TextSpan(text: code.substring(cursor)));
    }

    return TextSpan(
      style: baseStyle.copyWith(color: palette.plain),
      children: spans,
    );
  }
}

/// A [TextEditingController] that renders live syntax-highlighted code.
class SyntaxHighlightController extends TextEditingController {
  SyntaxHighlightController({this.language = 'text', super.text});

  String language;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final baseStyle = style ?? const TextStyle(fontFamily: 'Menlo');
    final brightness = Theme.of(context).brightness;
    return MateSyntaxHighlighter.buildSpan(
      code: text,
      language: language,
      baseStyle: baseStyle,
      brightness: brightness,
    );
  }
}
