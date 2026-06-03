import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _sessionKey = 'lmdb_biometric_session';
const _legacyRefreshTokenKey = 'lmdb_biometric_refresh_token';
const _iosStorageOptions = IOSOptions(
  accountName: 'lmdb_biometric',
  accessibility: KeychainAccessibility.first_unlock_this_device,
);

/// Device biometrics + secure storage for quick sign-in after password login.
class BiometricAuthService {
  BiometricAuthService({
    LocalAuthentication? localAuth,
    FlutterSecureStorage? secureStorage,
  })  : _localAuth = localAuth ?? LocalAuthentication(),
        _secureStorage = secureStorage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: _iosStorageOptions,
            );

  final LocalAuthentication _localAuth;
  final FlutterSecureStorage _secureStorage;

  Future<void> _saveQueue = Future<void>.value();
  String? _lastSavedSessionJson;

  bool get isSupportedPlatform =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid || Platform.isMacOS);

  bool _isDuplicateKeychainError(PlatformException error) {
    final blob = '${error.code} ${error.message} ${error.details}'.toLowerCase();
    return blob.contains('25299') || blob.contains('already exists');
  }

  bool _isInvalidRefreshTokenError(Object error) {
    if (error is! AuthException) return false;
    final message = error.message.toLowerCase();
    // Covers expired/revoked tokens and server-side session deletion.
    return message.contains('invalid refreshtoken') ||
        message.contains('invalid refresh token') ||
        message.contains('session_not_found') ||
        message.contains('session from session_id') ||
        (error.statusCode == '403');
  }

  Future<void> _deleteStoredKeys() async {
    const keys = [_sessionKey, _legacyRefreshTokenKey];
    const variants = <IOSOptions>[
      _iosStorageOptions,
      IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device,
      ),
      IOSOptions(),
    ];
    for (final key in keys) {
      for (final options in variants) {
        try {
          await _secureStorage.delete(
            key: key,
            iOptions: options,
          );
        } on PlatformException {
          // Best-effort cleanup for legacy entries.
        }
      }
    }
  }

  Future<void> _writeSessionJson(String json) async {
    await _deleteStoredKeys();
    try {
      await _secureStorage.write(
        key: _sessionKey,
        value: json,
        iOptions: _iosStorageOptions,
      );
    } on PlatformException catch (error) {
      if (!_isDuplicateKeychainError(error)) rethrow;
      await _deleteStoredKeys();
      await _secureStorage.write(
        key: _sessionKey,
        value: json,
        iOptions: _iosStorageOptions,
      );
    }
  }

  Future<String?> _readStoredValue(String key) async {
    try {
      return await _secureStorage.read(
        key: key,
        iOptions: _iosStorageOptions,
      );
    } on PlatformException {
      return null;
    }
  }

  Future<String?> _readSessionJson() async {
    final sessionJson = await _readStoredValue(_sessionKey);
    if (sessionJson != null && sessionJson.isNotEmpty) {
      return sessionJson;
    }
    return null;
  }

  Future<String?> _readLegacyRefreshToken() async {
    final token = await _readStoredValue(_legacyRefreshTokenKey);
    if (token != null && token.isNotEmpty) return token;

    const legacyVariants = <IOSOptions>[
      IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device,
      ),
      IOSOptions(),
    ];
    for (final options in legacyVariants) {
      try {
        final token = await _secureStorage.read(
          key: _legacyRefreshTokenKey,
          iOptions: options,
        );
        if (token != null && token.isNotEmpty) return token;
      } on PlatformException {
        continue;
      }
    }
    return null;
  }

  Future<bool> hasSavedCredentials() async {
    if (!isSupportedPlatform) return false;
    try {
      final sessionJson = await _readSessionJson();
      if (sessionJson != null) return true;
      final legacyToken = await _readLegacyRefreshToken();
      return legacyToken != null;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> canUseBiometrics() async {
    if (!isSupportedPlatform) return false;
    try {
      if (!await _localAuth.isDeviceSupported()) return false;
      final types = await _localAuth.getAvailableBiometrics();
      if (types.isNotEmpty) return true;
      return await _localAuth.canCheckBiometrics;
    } on PlatformException {
      return false;
    }
  }

  Future<List<BiometricType>> availableBiometricTypes() async {
    if (!isSupportedPlatform) return const [];
    try {
      return await _localAuth.getAvailableBiometrics();
    } on PlatformException {
      return const [];
    }
  }

  Future<bool> canQuickSignIn() async {
    return await hasSavedCredentials() && await canUseBiometrics();
  }

  Future<void> saveSession(Session session) async {
    final refreshToken = session.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) return;

    final sessionJson = jsonEncode(session.toJson());
    if (sessionJson == _lastSavedSessionJson) return;

    final completer = Completer<void>();
    _saveQueue = _saveQueue.then((_) async {
      try {
        await _writeSessionJson(sessionJson);
        _lastSavedSessionJson = sessionJson;
        completer.complete();
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    await completer.future;
  }

  /// Keep saved credentials when signing out so Face ID can sign back in.
  Future<void> clearSavedSession() async {
    final completer = Completer<void>();
    _saveQueue = _saveQueue.then((_) async {
      try {
        await _deleteStoredKeys();
        _lastSavedSessionJson = null;
        completer.complete();
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    await completer.future;
  }

  bool _isBenignAuthFailure(PlatformException error) {
    switch (error.code) {
      case 'UserCanceled':
      case 'Canceled':
      case 'UserFallback':
      case 'AuthenticationFailed':
      case 'NotAvailable':
      case 'NotEnrolled':
      case 'LockedOut':
      case 'PermanentlyLockedOut':
      case 'PasscodeNotSet':
        return true;
      default:
        return false;
    }
  }

  Future<bool> authenticate() async {
    if (!await canUseBiometrics()) return false;
    try {
      return await _localAuth.authenticate(
        localizedReason: 'Unlock LMDb',
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );
    } on PlatformException catch (error) {
      if (_isBenignAuthFailure(error)) return false;
      rethrow;
    }
  }

  Never _throwExpiredCredentials() {
    throw const AuthException(
      'Saved sign-in expired. Sign in with your password.',
    );
  }

  Future<void> _restoreFromLegacyRefreshToken(String refreshToken) async {
    try {
      final response =
          await Supabase.instance.client.auth.setSession(refreshToken);
      if (response.session == null) {
        await clearSavedSession();
        _throwExpiredCredentials();
      }
      await saveSession(response.session!);
    } on AuthException {
      // Any auth error here means the token is no longer valid.
      await clearSavedSession();
      _throwExpiredCredentials();
    }
  }

  Future<void> _restoreFromStoredSessionJson(String sessionJson) async {
    final stored = Session.fromJson(
      json.decode(sessionJson) as Map<String, dynamic>,
    );
    final refreshToken = stored?.refreshToken;
    if (stored == null || refreshToken == null || refreshToken.isEmpty) {
      await clearSavedSession();
      _throwExpiredCredentials();
    }

    try {
      final AuthResponse response;
      if (stored.isExpired) {
        response = await Supabase.instance.client.auth.refreshSession(
          refreshToken,
        );
      } else {
        response = await Supabase.instance.client.auth.setSession(
          refreshToken,
          accessToken: stored.accessToken,
        );
      }
      if (response.session == null) {
        await clearSavedSession();
        _throwExpiredCredentials();
      }
      await saveSession(response.session!);
    } on AuthException {
      // Any auth error (expired, revoked, session_not_found, etc.) means
      // the saved session is no longer valid — clear it and ask for password.
      await clearSavedSession();
      _throwExpiredCredentials();
    }
  }

  Future<void> restoreSession() async {
    final sessionJson = await _readSessionJson();
    final legacyRefreshToken = sessionJson == null
        ? await _readLegacyRefreshToken()
        : null;

    if (sessionJson == null &&
        (legacyRefreshToken == null || legacyRefreshToken.isEmpty)) {
      throw const AuthException(
        'Sign in with email and password once to enable Face ID.',
      );
    }

    final authenticated = await authenticate();
    if (!authenticated) {
      throw const AuthException('Sign in cancelled.');
    }

    if (sessionJson != null) {
      await _restoreFromStoredSessionJson(sessionJson);
      return;
    }

    await _restoreFromLegacyRefreshToken(legacyRefreshToken!);
  }
}
