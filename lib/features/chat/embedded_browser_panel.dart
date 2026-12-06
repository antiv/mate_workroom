import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/theme/mate_theme.dart';

/// Embedded right-side WebView browser panel (macOS WKWebView, iOS, Android)
/// with navigation controls, URL bar, and "Send URL to chat".
class EmbeddedBrowserPanel extends StatefulWidget {
  const EmbeddedBrowserPanel({
    super.key,
    required this.initialUrl,
    required this.onSendUrlToChat,
    required this.onClose,
    this.width = 480,
  });

  final String initialUrl;
  final ValueChanged<String> onSendUrlToChat;
  final VoidCallback onClose;
  final double width;

  static bool get isSupported =>
      Platform.isMacOS || Platform.isIOS || Platform.isAndroid;

  @override
  State<EmbeddedBrowserPanel> createState() => _EmbeddedBrowserPanelState();
}

class _EmbeddedBrowserPanelState extends State<EmbeddedBrowserPanel> {
  late final TextEditingController _urlController;
  WebViewController? _controller;
  double _progress = 0;
  String _currentUrl = '';

  @override
  void initState() {
    super.initState();
    _currentUrl = _normalizeUrl(widget.initialUrl);
    _urlController = TextEditingController(text: _currentUrl);
    _initController();
  }

  @override
  void didUpdateWidget(covariant EmbeddedBrowserPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialUrl != widget.initialUrl &&
        widget.initialUrl.trim().isNotEmpty) {
      _navigateTo(widget.initialUrl);
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  String _normalizeUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return 'https://$trimmed';
    }
    return trimmed;
  }

  void _initController() {
    if (!EmbeddedBrowserPanel.isSupported) return;
    final ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100.0);
          },
          onPageStarted: (url) {
            if (!mounted) return;
            setState(() {
              _currentUrl = url;
              _urlController.text = url;
            });
          },
          onPageFinished: (url) {
            if (!mounted) return;
            setState(() {
              _currentUrl = url;
              _urlController.text = url;
              _progress = 0;
            });
          },
        ),
      );
    if (_currentUrl.isNotEmpty) {
      final uri = Uri.tryParse(_currentUrl);
      if (uri != null) {
        ctrl.loadRequest(uri);
      }
    }
    _controller = ctrl;
  }

  void _navigateTo(String raw) {
    final normalized = _normalizeUrl(raw);
    if (normalized.isEmpty) return;
    setState(() {
      _currentUrl = normalized;
      _urlController.text = normalized;
    });
    final uri = Uri.tryParse(normalized);
    if (uri != null) {
      _controller?.loadRequest(uri);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return SizedBox(
      width: widget.width,
      child: Material(
        color: mate.bgSurface,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: mate.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Browser toolbar
              Container(
                height: 54,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: mate.border)),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      iconSize: 16,
                      constraints:
                          const BoxConstraints.tightFor(width: 28, height: 28),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: () async {
                        if (await _controller?.canGoBack() == true) {
                          await _controller?.goBack();
                        }
                      },
                    ),
                    IconButton(
                      tooltip: 'Forward',
                      iconSize: 16,
                      constraints:
                          const BoxConstraints.tightFor(width: 28, height: 28),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.arrow_forward_rounded),
                      onPressed: () async {
                        if (await _controller?.canGoForward() == true) {
                          await _controller?.goForward();
                        }
                      },
                    ),
                    IconButton(
                      tooltip: 'Reload',
                      iconSize: 16,
                      constraints:
                          const BoxConstraints.tightFor(width: 28, height: 28),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: () => _controller?.reload(),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: SizedBox(
                        height: 32,
                        child: TextField(
                          controller: _urlController,
                          onSubmitted: _navigateTo,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: mate.textPrimary,
                            fontSize: 12,
                          ),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: mate.bgSurface2,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            hintText: 'https://...',
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Send URL to chat',
                      iconSize: 16,
                      constraints:
                          const BoxConstraints.tightFor(width: 28, height: 28),
                      padding: EdgeInsets.zero,
                      icon: Icon(Icons.add_comment_outlined, color: mate.accent),
                      onPressed: () => widget.onSendUrlToChat(_currentUrl),
                    ),
                    IconButton(
                      tooltip: 'Open in external browser',
                      iconSize: 16,
                      constraints:
                          const BoxConstraints.tightFor(width: 28, height: 28),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.open_in_new_rounded),
                      onPressed: () {
                        final uri = Uri.tryParse(_currentUrl);
                        if (uri != null) {
                          launchUrl(uri, mode: LaunchMode.externalApplication);
                        }
                      },
                    ),
                    IconButton(
                      tooltip: 'Close browser',
                      iconSize: 17,
                      constraints:
                          const BoxConstraints.tightFor(width: 28, height: 28),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.close_rounded),
                      onPressed: widget.onClose,
                    ),
                  ],
                ),
              ),
              if (_progress > 0 && _progress < 1)
                LinearProgressIndicator(
                  value: _progress,
                  minHeight: 2,
                  color: mate.accent,
                  backgroundColor: Colors.transparent,
                ),
              Expanded(
                child: _controller != null
                    ? WebViewWidget(controller: _controller!)
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            'Embedded WebView is supported on macOS, iOS, and Android.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: mate.textSecondary,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
