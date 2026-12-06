import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

class PkcePair {
  const PkcePair({
    required this.verifier,
    required this.challenge,
    required this.state,
  });

  final String verifier;
  final String challenge;
  final String state;

  static const _unreservedChars =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';

  static PkcePair generate({int verifierLength = 64, int stateLength = 32}) {
    assert(verifierLength >= 43 && verifierLength <= 128);
    final random = Random.secure();
    final verifier = _randomString(random, verifierLength);
    final challenge = computeS256Challenge(verifier);
    final state = _randomString(random, stateLength);
    return PkcePair(verifier: verifier, challenge: challenge, state: state);
  }

  static String computeS256Challenge(String verifier) {
    final digest = sha256.convert(ascii.encode(verifier));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  static String _randomString(Random random, int length) {
    final chars = List<int>.generate(
      length,
      (_) => _unreservedChars.codeUnitAt(random.nextInt(_unreservedChars.length)),
      growable: false,
    );
    return String.fromCharCodes(chars);
  }
}
