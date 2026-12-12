import 'dart:convert';

enum CanvasViewMode {
  code,
  split,
  preview,
}

class CanvasDocument {
  const CanvasDocument({
    required this.title,
    required this.language,
    required this.content,
    this.filePath,
  });

  final String title;
  final String language;
  final String content;
  final String? filePath;

  CanvasDocument copyWith({
    String? title,
    String? language,
    String? content,
    String? filePath,
  }) {
    return CanvasDocument(
      title: title ?? this.title,
      language: language ?? this.language,
      content: content ?? this.content,
      filePath: filePath ?? this.filePath,
    );
  }

  static const List<String> supportedLanguages = [
    'html',
    'svg',
    'mermaid',
    'markdown',
    'css',
    'json',
    'javascript',
    'python',
    'dart',
    'bash',
  ];

  static String normalizeLanguage(String raw) {
    final l = raw.trim().toLowerCase();
    return switch (l) {
      'htm' => 'html',
      'md' => 'markdown',
      'js' => 'javascript',
      'py' => 'python',
      'sh' || 'zsh' || 'shell' => 'bash',
      'mmd' => 'mermaid',
      '' || 'code' => 'html',
      _ => l,
    };
  }

  static bool supportsLivePreview(String language) {
    final norm = normalizeLanguage(language);
    return const {'html', 'svg', 'mermaid', 'markdown', 'css', 'json'}
        .contains(norm);
  }

  static bool usesWebViewPreview(String language) {
    final norm = normalizeLanguage(language);
    return const {'html', 'svg', 'mermaid', 'css'}.contains(norm);
  }

  static String defaultExtensionFor(String language) {
    return switch (normalizeLanguage(language)) {
      'html' => '.html',
      'svg' => '.svg',
      'mermaid' => '.mmd',
      'markdown' => '.md',
      'css' => '.css',
      'json' => '.json',
      'javascript' => '.js',
      'python' => '.py',
      'dart' => '.dart',
      'bash' => '.sh',
      _ => '.txt',
    };
  }

  static String defaultTitleFor(String language) {
    final norm = normalizeLanguage(language);
    return 'canvas${defaultExtensionFor(norm)}';
  }

  /// Builds a self-contained HTML document for WebView-backed live previews
  /// (`html`, `svg`, `mermaid`, `css`).
  static String buildPreviewHtml({
    required String language,
    required String content,
    required bool isDark,
  }) {
    final norm = normalizeLanguage(language);
    final bg = isDark ? '#0d1117' : '#ffffff';
    final fg = isDark ? '#e6edf3' : '#1f2328';
    final surface = isDark ? '#161b22' : '#f6f8fa';
    final border = isDark ? '#30363d' : '#d0d7de';

    if (norm == 'svg') {
      return '''<!doctype html>
<html>
<head>
<meta charset="utf-8" />
<style>
  html, body {
    margin: 0; padding: 16px; min-height: 100vh; box-sizing: border-box;
    display: flex; align-items: center; justify-content: center;
    background: $bg; color: $fg; font-family: -apple-system, BlinkMacSystemFont, sans-serif;
  }
  svg { max-width: 100%; height: auto; }
</style>
</head>
<body>$content</body>
</html>''';
    }

    if (norm == 'mermaid') {
      final escaped = const HtmlEscape().convert(content);
      final mermaidTheme = isDark ? 'dark' : 'default';
      return '''<!doctype html>
<html>
<head>
<meta charset="utf-8" />
<style>
  html, body {
    margin: 0; padding: 16px; min-height: 100vh; box-sizing: border-box;
    display: flex; align-items: center; justify-content: center;
    background: $bg; color: $fg; font-family: -apple-system, BlinkMacSystemFont, sans-serif;
  }
  .mermaid { width: 100%; display: flex; justify-content: center; }
  .err { color: #f85149; font-family: monospace; white-space: pre-wrap; padding: 12px; border: 1px solid #f85149; border-radius: 8px; }
</style>
</head>
<body>
<div id="app" class="mermaid">$escaped</div>
<script type="module">
  try {
    const { default: mermaid } = await import('https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.esm.min.mjs');
    mermaid.initialize({ startOnLoad: false, theme: '$mermaidTheme', securityLevel: 'loose' });
    await mermaid.run({ querySelector: '.mermaid' });
  } catch (e) {
    document.getElementById('app').className = 'err';
    document.getElementById('app').textContent = 'Mermaid preview error: ' + (e?.message || e);
  }
</script>
</body>
</html>''';
    }

    if (norm == 'css') {
      return '''<!doctype html>
<html>
<head>
<meta charset="utf-8" />
<style>
  body { margin: 0; padding: 20px; background: $bg; color: $fg; font-family: -apple-system, BlinkMacSystemFont, sans-serif; }
  .card { background: $surface; border: 1px solid $border; border-radius: 12px; padding: 18px; max-width: 440px; }
  .row { display: flex; gap: 8px; margin-top: 12px; }
  button { padding: 8px 14px; border-radius: 8px; border: 1px solid $border; cursor: pointer; }
  $content
</style>
</head>
<body>
  <div class="card">
    <h2>CSS Live Preview</h2>
    <p>Edit the stylesheet to preview typography, colors, borders, and layout in real time.</p>
    <div class="row">
      <button class="primary">Primary Action</button>
      <button class="secondary">Secondary</button>
    </div>
  </div>
</body>
</html>''';
    }

    // HTML
    final lower = content.toLowerCase();
    if (lower.contains('<html') || lower.contains('<!doctype')) {
      return content;
    }
    return '''<!doctype html>
<html>
<head>
<meta charset="utf-8" />
<style>
  body { margin: 16px; background: $bg; color: $fg; font-family: -apple-system, BlinkMacSystemFont, sans-serif; }
</style>
</head>
<body>$content</body>
</html>''';
  }

  static CanvasDocument defaultStarter() {
    return const CanvasDocument(
      title: 'canvas.html',
      language: 'html',
      content: '''<!doctype html>
<html>
<head>
  <meta charset="utf-8" />
  <style>
    body {
      margin: 0; padding: 24px; min-height: 100vh; box-sizing: border-box;
      font-family: -apple-system, BlinkMacSystemFont, sans-serif;
      background: #0d1117; color: #e6edf3;
      display: flex; align-items: center; justify-content: center;
    }
    .card {
      background: #161b22; border: 1px solid #30363d; border-radius: 14px;
      padding: 24px; max-width: 360px; text-align: center;
    }
    h2 { margin: 0 0 8px; font-size: 18px; }
    p { margin: 0 0 16px; color: #8b949e; font-size: 13px; }
    button {
      background: #468de5; color: #fff; border: none; border-radius: 8px;
      padding: 8px 16px; font-weight: 600; cursor: pointer;
    }
  </style>
</head>
<body>
  <div class="card">
    <h2>MATE Live Canvas</h2>
    <p>Edit HTML, SVG, Mermaid, CSS, or Markdown and see changes live.</p>
    <button onclick="this.textContent='Clicked!'">Test Interaction</button>
  </div>
</body>
</html>''',
    );
  }
}
