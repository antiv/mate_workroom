import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class TokenPair {
  const TokenPair({
    required this.accessToken,
    required this.refreshToken,
    this.expiresAt,
  });

  final String accessToken;
  final String refreshToken;
  final DateTime? expiresAt;

  bool get isExpiredOrExpiringSoon {
    if (expiresAt == null) return false;
    return DateTime.now().toUtc().isAfter(
          expiresAt!.toUtc().subtract(const Duration(seconds: 30)),
        );
  }

  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        'refresh_token': refreshToken,
        if (expiresAt != null) 'expires_at': expiresAt!.toUtc().toIso8601String(),
      };

  factory TokenPair.fromTokenResponse(Map<String, dynamic> json) {
    final expiresIn = (json['expires_in'] as num?)?.toInt();
    return TokenPair(
      accessToken: json['access_token'] as String,
      refreshToken: json['refresh_token'] as String,
      expiresAt: expiresIn != null
          ? DateTime.now().toUtc().add(Duration(seconds: expiresIn))
          : null,
    );
  }

  factory TokenPair.fromJson(Map<String, dynamic> json) {
    final rawExpiresAt = json['expires_at'] as String?;
    return TokenPair(
      accessToken: json['access_token'] as String,
      refreshToken: json['refresh_token'] as String,
      expiresAt: rawExpiresAt != null ? DateTime.tryParse(rawExpiresAt) : null,
    );
  }
}

abstract class TokenStorage {
  Future<TokenPair?> read(String serverId);
  Future<void> write(String serverId, TokenPair tokens);
  Future<void> delete(String serverId);
}

class SecureTokenStorage implements TokenStorage {
  SecureTokenStorage({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              mOptions: MacOsOptions(
                usesDataProtectionKeychain: false,
                accountName: 'mate_desktop',
              ),
            );

  final FlutterSecureStorage _storage;
  final Map<String, TokenPair> _cache = {};

  /// In unsigned macOS debug builds, every `flutter run` produces a new ad-hoc
  /// CDHash, causing login Keychain to prompt for password on every launch even
  /// after "Always Allow". Store debug tokens in a user-only (0600) file under
  /// Application Support, while Release builds use macOS Keychain directly.
  bool get _useDebugFileStore => kDebugMode && Platform.isMacOS;

  String _key(String serverId) => 'mate_tokens_$serverId';

  Future<File> _debugStoreFile() async {
    final dir = await getApplicationSupportDirectory();
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return File(p.join(dir.path, 'tokens.debug.json'));
  }

  Future<Map<String, dynamic>> _readDebugMap() async {
    final file = await _debugStoreFile();
    if (!file.existsSync()) return {};
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return {};
  }

  Future<void> _writeDebugMap(Map<String, dynamic> data) async {
    final file = await _debugStoreFile();
    await file.writeAsString(jsonEncode(data), flush: true);
    try {
      await Process.run('chmod', ['600', file.path]);
    } catch (_) {}
  }

  @override
  Future<TokenPair?> read(String serverId) async {
    final cached = _cache[serverId];
    if (cached != null) return cached;

    if (_useDebugFileStore) {
      final map = await _readDebugMap();
      final entry = map[serverId];
      if (entry is Map<String, dynamic>) {
        final pair = TokenPair.fromJson(entry);
        _cache[serverId] = pair;
        return pair;
      }
      return null;
    }

    final raw = await _storage.read(key: _key(serverId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final pair = TokenPair.fromJson(decoded);
        _cache[serverId] = pair;
        return pair;
      }
    } catch (_) {
      // Corrupt entry; ignore and let the user sign in again.
    }
    return null;
  }

  @override
  Future<void> write(String serverId, TokenPair tokens) async {
    _cache[serverId] = tokens;
    if (_useDebugFileStore) {
      final map = await _readDebugMap();
      map[serverId] = tokens.toJson();
      await _writeDebugMap(map);
      return;
    }
    await _storage.write(
      key: _key(serverId),
      value: jsonEncode(tokens.toJson()),
    );
  }

  @override
  Future<void> delete(String serverId) async {
    _cache.remove(serverId);
    if (_useDebugFileStore) {
      final map = await _readDebugMap();
      map.remove(serverId);
      await _writeDebugMap(map);
      return;
    }
    await _storage.delete(key: _key(serverId));
  }
}

class InMemoryTokenStorage implements TokenStorage {
  final Map<String, TokenPair> _store = {};

  @override
  Future<TokenPair?> read(String serverId) async => _store[serverId];

  @override
  Future<void> write(String serverId, TokenPair tokens) async {
    _store[serverId] = tokens;
  }

  @override
  Future<void> delete(String serverId) async {
    _store.remove(serverId);
  }
}
