import 'dart:async';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart' as dww;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_windows/webview_windows.dart' as win_wv;

import '../../core/theme/mate_theme.dart';

/// Embedded right-side browser panel:
/// - macOS / iOS / Android: inline `webview_flutter` (WKWebView / Android WebView)
/// - Windows: inline `webview_windows` (Microsoft Edge WebView2)
/// - Linux: native WebKitGTK window managed via `desktop_webview_window`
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
      Platform.isMacOS ||
      Platform.isWindows ||
      Platform.isLinux ||
      Platform.isIOS ||
      Platform.isAndroid;

  static bool get isInlineSupported =>
      Platform.isMacOS ||
      Platform.isWindows ||
      Platform.isIOS ||
      Platform.isAndroid;

  @override
  State<EmbeddedBrowserPanel> createState() => _EmbeddedBrowserPanelState();
}

class _EmbeddedBrowserPanelState extends State<EmbeddedBrowserPanel> {
  late final TextEditingController _urlController;

  // macOS / iOS / Android
  wf.WebViewController? _wfController;

  // Windows (WebView2)
  win_wv.WebviewController? _winController;
  bool _winReady = false;
  String? _winError;
  StreamSubscription<String>? _winUrlSub;
  StreamSubscription<win_wv.LoadingState>? _winLoadingSub;

  // Linux (WebKitGTK native window)
  dww.Webview? _linuxWebview;
  bool _linuxLaunching = false;
  String? _linuxError;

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
    _winUrlSub?.cancel();
    _winLoadingSub?.cancel();
    _winController?.dispose();
    _linuxWebview?.close();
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
    if (Platform.isWindows) {
      unawaited(_initWindowsWebview());
      return;
    }
    if (Platform.isLinux) {
      if (_currentUrl.isNotEmpty) {
        unawaited(_openOrUpdateLinuxWindow(_currentUrl));
      }
      return;
    }
    if (Platform.isMacOS || Platform.isIOS || Platform.isAndroid) {
      final ctrl = wf.WebViewController()
        ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          wf.NavigationDelegate(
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
      _wfController = ctrl;
    }
  }

  Future<void> _initWindowsWebview() async {
    final ctrl = win_wv.WebviewController();
    _winController = ctrl;
    try {
      await ctrl.initialize();
      _winUrlSub = ctrl.url.listen((url) {
        if (!mounted || url.isEmpty) return;
        setState(() {
          _currentUrl = url;
          _urlController.text = url;
        });
      });
      _winLoadingSub = ctrl.loadingState.listen((state) {
        if (!mounted) return;
        setState(() {
          _progress = state == win_wv.LoadingState.loading ? 0.5 : 0;
        });
      });
      if (_currentUrl.isNotEmpty) {
        await ctrl.loadUrl(_currentUrl);
      }
      if (mounted) {
        setState(() {
          _winReady = true;
          _winError = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _winReady = false;
          _winError =
              'Microsoft Edge WebView2 failed to initialize: $e\nEnsure WebView2 Runtime is installed.';
        });
      }
    }
  }

  Future<void> _openOrUpdateLinuxWindow(String url) async {
    if (!Platform.isLinux || _linuxLaunching) return;
    setState(() {
      _linuxLaunching = true;
      _linuxError = null;
    });
    try {
      if (_linuxWebview == null) {
        final wv = await dww.WebviewWindow.create(
          configuration: const dww.CreateConfiguration(
            windowWidth: 1024,
            windowHeight: 740,
            title: 'MATE Browser',
          ),
        );
        wv.onClose.whenComplete(() {
          if (mounted) {
            setState(() => _linuxWebview = null);
          } else {
            _linuxWebview = null;
          }
        });
        _linuxWebview = wv;
      }
      _linuxWebview!.launch(url);
      if (mounted) {
        setState(() => _linuxLaunching = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _linuxLaunching = false;
          _linuxError =
              'Linux WebKitGTK browser could not start: $e\nEnsure libwebkit2gtk-4.1 is installed.';
        });
      }
    }
  }

  void _navigateTo(String raw) {
    final normalized = _normalizeUrl(raw);
    if (normalized.isEmpty) return;
    setState(() {
      _currentUrl = normalized;
      _urlController.text = normalized;
    });
    if (Platform.isWindows) {
      if (_winReady) {
        unawaited(_winController?.loadUrl(normalized));
      }
      return;
    }
    if (Platform.isLinux) {
      unawaited(_openOrUpdateLinuxWindow(normalized));
      return;
    }
    final uri = Uri.tryParse(normalized);
    if (uri != null) {
      _wfController?.loadRequest(uri);
    }
  }

  Future<void> _goBack() async {
    if (Platform.isWindows) {
      await _winController?.goBack();
    } else if (Platform.isLinux) {
      _linuxWebview?.back();
    } else if (_wfController != null && await _wfController!.canGoBack()) {
      await _wfController!.goBack();
    }
  }

  Future<void> _goForward() async {
    if (Platform.isWindows) {
      await _winController?.goForward();
    } else if (Platform.isLinux) {
      _linuxWebview?.forward();
    } else if (_wfController != null && await _wfController!.canGoForward()) {
      await _wfController!.goForward();
    }
  }

  Future<void> _reload() async {
    if (Platform.isWindows) {
      await _winController?.reload();
    } else if (Platform.isLinux) {
      if (_linuxWebview != null) {
        _linuxWebview!.reload();
      } else if (_currentUrl.isNotEmpty) {
        await _openOrUpdateLinuxWindow(_currentUrl);
      }
    } else {
      await _wfController?.reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return SizedBox(
      width: widget.width,
      child: Container(
        decoration: BoxDecoration(
          color: mate.bgPage,
          border: Border(left: BorderSide(color: mate.border)),
        ),
        child: Column(
          children: [
            // Toolbar
            Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: mate.bgSurface,
                border: Border(bottom: BorderSide(color: mate.border)),
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    iconSize: 17,
                    constraints:
                        const BoxConstraints.tightFor(width: 28, height: 28),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: _goBack,
                  ),
                  IconButton(
                    tooltip: 'Forward',
                    iconSize: 17,
                    constraints:
                        const BoxConstraints.tightFor(width: 28, height: 28),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.arrow_forward_rounded),
                    onPressed: _goForward,
                  ),
                  IconButton(
                    tooltip: 'Reload',
                    iconSize: 17,
                    constraints:
                        const BoxConstraints.tightFor(width: 28, height: 28),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: _reload,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SizedBox(
                      height: 32,
                      child: TextField(
                        controller: _urlController,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mate.textPrimary,
                          fontSize: 12.5,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: 'https://...',
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          filled: true,
                          fillColor: mate.bgSurface2,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: mate.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: mate.border),
                          ),
                        ),
                        onSubmitted: _navigateTo,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Send current URL to chat',
                    iconSize: 17,
                    constraints:
                        const BoxConstraints.tightFor(width: 30, height: 30),
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      Icons.add_comment_outlined,
                      color: mate.accent,
                    ),
                    onPressed: _currentUrl.isEmpty
                        ? null
                        : () => widget.onSendUrlToChat(_currentUrl),
                  ),
                  IconButton(
                    tooltip: 'Open in external browser',
                    iconSize: 17,
                    constraints:
                        const BoxConstraints.tightFor(width: 30, height: 30),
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
                    iconSize: 18,
                    constraints:
                        const BoxConstraints.tightFor(width: 30, height: 30),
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
              child: _buildWebViewBody(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWebViewBody(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    if (Platform.isWindows) {
      if (_winError != null) {
        return _buildMessage(context, _winError!, isError: true);
      }
      if (!_winReady || _winController == null) {
        return const Center(child: CircularProgressIndicator());
      }
      return win_wv.Webview(_winController!);
    }

    if (Platform.isLinux) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.language_rounded, size: 42, color: mate.accent),
              const SizedBox(height: 12),
              Text(
                _linuxWebview != null
                    ? 'MATE Browser window is active'
                    : 'Linux Native WebKit Browser',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: mate.textPrimary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                _currentUrl.isNotEmpty
                    ? _currentUrl
                    : 'Enter a URL above to open the native WebKit browser window.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: mate.textSecondary,
                ),
                textAlign: TextAlign.center,
              ),
              if (_linuxError != null) ...[
                const SizedBox(height: 12),
                Text(
                  _linuxError!,
                  style: theme.textTheme.bodySmall?.copyWith(color: mate.danger),
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _linuxLaunching || _currentUrl.isEmpty
                    ? null
                    : () => _openOrUpdateLinuxWindow(_currentUrl),
                icon: _linuxLaunching
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.open_in_browser_rounded, size: 17),
                label: Text(
                  _linuxWebview != null
                      ? 'Reload Browser Window'
                      : 'Open Browser Window',
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_wfController == null) {
      return _buildMessage(
        context,
        'Embedded browser is unavailable on this platform.',
      );
    }
    return wf.WebViewWidget(controller: _wfController!);
  }

  Widget _buildMessage(
    BuildContext context,
    String text, {
    bool isError = false,
  }) {
    final mate = context.mate;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          text,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: isError ? mate.danger : mate.textSecondary,
              ),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
