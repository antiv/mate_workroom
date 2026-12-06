import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../api/api_exceptions.dart';
import 'pkce.dart';
import 'token_storage.dart';

typedef LaunchBrowserCallback = Future<bool> Function(Uri uri);

class LoopbackAuthFlow {
  LoopbackAuthFlow({
    http.Client? httpClient,
    LaunchBrowserCallback? launchBrowser,
    this.clientId = 'mate-desktop',
    this.timeout = const Duration(minutes: 5),
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        _launchBrowser = launchBrowser ??
            ((uri) => launchUrl(uri, mode: LaunchMode.externalApplication));

  final http.Client _httpClient;
  final bool _ownsClient;
  final LaunchBrowserCallback _launchBrowser;
  final String clientId;
  final Duration timeout;

  HttpServer? _activeServer;
  Completer<Map<String, String>>? _activeCallback;

  String get defaultDeviceName {
    final host = Platform.localHostname.trim();
    final os = Platform.operatingSystem;
    final raw = host.isNotEmpty ? 'MATE Workroom ($host)' : 'MATE Workroom ($os)';
    return raw.length > 100 ? raw.substring(0, 100) : raw;
  }

  Future<void> cancel() async {
    if (_activeCallback != null && !_activeCallback!.isCompleted) {
      _activeCallback!.completeError(
        const AuthFlowException(
          'Sign-in was cancelled.',
          errorCode: 'cancelled',
        ),
      );
    }
    await _closeServer();
  }

  Future<TokenPair> signIn({
    required Uri baseUri,
    String? deviceName,
  }) async {
    await cancel();

    final pkce = PkcePair.generate();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _activeServer = server;

    final redirectUri = 'http://127.0.0.1:${server.port}/callback';
    final callbackCompleter = Completer<Map<String, String>>();
    _activeCallback = callbackCompleter;

    server.listen((HttpRequest request) async {
      if (request.uri.path != '/callback') {
        request.response
          ..statusCode = HttpStatus.notFound
          ..headers.contentType = ContentType.text
          ..write('Not found');
        await request.response.close();
        return;
      }

      final params = request.uri.queryParameters;
      final error = params['error'];
      final returnedState = params['state'];

      if (error != null && error.isNotEmpty) {
        await _respondHtml(
          request.response,
          title: 'MATE Workroom — Sign-in cancelled',
          heading: 'Sign-in was not completed',
          body: 'You can close this tab and return to MATE Workroom.',
          isError: true,
        );
        if (!callbackCompleter.isCompleted) {
          callbackCompleter.complete(params);
        }
        return;
      }

      if (returnedState != pkce.state) {
        await _respondHtml(
          request.response,
          title: 'MATE Workroom — Invalid state',
          heading: 'Sign-in verification failed',
          body: 'The state parameter did not match. Please try signing in again.',
          isError: true,
        );
        if (!callbackCompleter.isCompleted) {
          callbackCompleter.completeError(
            const AuthFlowException(
              'OAuth state mismatch.',
              errorCode: 'state_mismatch',
            ),
          );
        }
        return;
      }

      await _respondHtml(
        request.response,
        title: 'MATE Workroom — Signed in',
        heading: 'Signed in to MATE Workroom',
        body: 'You can close this browser tab and return to the app.',
      );
      if (!callbackCompleter.isCompleted) {
        callbackCompleter.complete(params);
      }
    });

    try {
      final authorizeUri = baseUri.resolve('/auth/app/authorize').replace(
        queryParameters: {
          'response_type': 'code',
          'client_id': clientId,
          'redirect_uri': redirectUri,
          'code_challenge': pkce.challenge,
          'code_challenge_method': 'S256',
          'state': pkce.state,
          'device_name': (deviceName ?? defaultDeviceName).trim(),
        },
      );

      final launched = await _launchBrowser(authorizeUri);
      if (!launched) {
        throw const AuthFlowException(
          'Could not open the system browser for sign-in.',
          errorCode: 'browser_launch_failed',
        );
      }

      final params = await callbackCompleter.future.timeout(
        timeout,
        onTimeout: () => throw const AuthFlowException(
          'Sign-in timed out waiting for browser callback.',
          errorCode: 'timeout',
        ),
      );

      final error = params['error'];
      if (error != null && error.isNotEmpty) {
        throw AuthFlowException(
          error == 'access_denied'
              ? 'Sign-in was denied in the browser.'
              : 'Authorization failed: $error',
          errorCode: error,
        );
      }

      final code = params['code'];
      if (code == null || code.isEmpty) {
        throw const AuthFlowException(
          'Authorization callback did not include a code.',
          errorCode: 'missing_code',
        );
      }

      return await _exchangeCode(
        baseUri: baseUri,
        code: code,
        redirectUri: redirectUri,
        codeVerifier: pkce.verifier,
      );
    } finally {
      await _closeServer();
    }
  }

  Future<TokenPair> _exchangeCode({
    required Uri baseUri,
    required String code,
    required String redirectUri,
    required String codeVerifier,
  }) async {
    final tokenUri = baseUri.resolve('/auth/app/token');
    final response = await _httpClient.post(
      tokenUri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode({
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': redirectUri,
        'client_id': clientId,
        'code_verifier': codeVerifier,
      }),
    );

    if (response.statusCode != 200) {
      String? errorCode;
      String message = 'Token exchange failed (${response.statusCode}).';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          errorCode = decoded['error'] as String?;
          message = (decoded['error_description'] as String?) ??
              errorCode ??
              message;
        }
      } catch (_) {}
      throw AuthFlowException(message, errorCode: errorCode);
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    return TokenPair.fromTokenResponse(decoded);
  }

  Future<void> _respondHtml(
    HttpResponse response, {
    required String title,
    required String heading,
    required String body,
    bool isError = false,
  }) async {
    final accent = isError ? '#b91c1c' : '#15803d';
    response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.html
      ..headers.set('Cache-Control', 'no-store')
      ..write('''
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>$title</title>
  <style>
    body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
           background: #0f172a; color: #f8fafc; display: flex; align-items: center;
           justify-content: center; min-height: 100vh; margin: 0; }
    .card { background: #1e293b; border-radius: 12px; padding: 32px 40px;
            max-width: 440px; text-align: center; box-shadow: 0 12px 32px rgba(0,0,0,.35); }
    h1 { font-size: 20px; margin: 0 0 12px; color: $accent; }
    p { font-size: 14px; color: #cbd5e1; margin: 0; line-height: 1.5; }
  </style>
</head>
<body>
  <div class="card">
    <h1>$heading</h1>
    <p>$body</p>
  </div>
</body>
</html>
''');
    await response.close();
  }

  Future<void> _closeServer() async {
    final server = _activeServer;
    _activeServer = null;
    _activeCallback = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  void dispose() {
    unawaited(cancel());
    if (_ownsClient) {
      _httpClient.close();
    }
  }
}
