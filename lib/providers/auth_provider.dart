import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/biometric_auth_service.dart';
import 'companions_provider.dart';
import 'locations_provider.dart';
import 'logs_provider.dart';

final biometricAuthServiceProvider = Provider<BiometricAuthService>(
  (ref) => BiometricAuthService(),
);

String supabasePersistSessionKey() {
  final url = dotenv.env['SUPABASE_URL']!;
  return 'sb-${Uri.parse(url).host.split('.').first}-auth-token';
}

class LocallySignedOut extends Notifier<bool> {
  @override
  bool build() => false;

  void markSignedOut() => state = true;
  void markSignedIn() => state = false;
}

/// After signing in on [AuthScreen], skip the launch Face ID gate and go
/// straight to home (avoids a second prompt / local_auth hang).
class BypassBiometricGate extends Notifier<bool> {
  @override
  bool build() => false;

  void enable() => state = true;
  void disable() => state = false;
}

final locallySignedOutProvider =
    NotifierProvider<LocallySignedOut, bool>(LocallySignedOut.new);

final bypassBiometricGateProvider =
    NotifierProvider<BypassBiometricGate, bool>(BypassBiometricGate.new);

/// Streams auth state. Emits the cached session immediately so the app
/// doesn't sit on a spinner while the device finishes a network token refresh.
final authStateProvider = StreamProvider<AuthState>((ref) async* {
  final auth = Supabase.instance.client.auth;
  yield AuthState(AuthChangeEvent.initialSession, auth.currentSession);
  yield* auth.onAuthStateChange;
});

/// Notifier for sign-up, sign-in, and sign-out actions.
class AuthNotifier extends AsyncNotifier<void> {
  BiometricAuthService get _biometrics =>
      ref.read(biometricAuthServiceProvider);

  void _markSignedIn() {
    ref.read(locallySignedOutProvider.notifier).markSignedIn();
  }

  bool get _isLocallySignedOut => ref.read(locallySignedOutProvider);

  void _invalidateUserData() {
    ref.invalidate(logsProvider);
    ref.invalidate(locationsProvider);
    ref.invalidate(companionsProvider);
    ref.invalidate(companionCountsProvider);
    ref.invalidate(companionSeatsByLogProvider);
    ref.invalidate(companionLastWatchedProvider);
  }

  Future<void> _removePersistedSession() async {
    final storage = SharedPreferencesLocalStorage(
      persistSessionKey: supabasePersistSessionKey(),
    );
    await storage.initialize();
    await storage.removePersistedSession();
  }

  /// Clears the in-memory Supabase session (keeps server refresh token valid).
  Future<void> _clearLocalAuthSession() async {
    await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
    await _removePersistedSession();
    Supabase.instance.client.auth.stopAutoRefresh();
  }

  @override
  Future<void> build() async {
    if (!_isLocallySignedOut) {
      await _syncBiometricCredentials();
    }
    ref.listen(authStateProvider, (previous, next) {
      next.whenData((state) {
        if (_isLocallySignedOut) return;
        final session = state.session;
        if (session == null) return;
        if (state.event == AuthChangeEvent.tokenRefreshed ||
            state.event == AuthChangeEvent.signedIn) {
          _biometrics.saveSession(session);
        }
        if (state.event == AuthChangeEvent.signedIn ||
            state.event == AuthChangeEvent.tokenRefreshed) {
          _markSignedIn();
        }
      });
    });
  }

  Future<void> _persistSupabaseSession(Session session) async {
    final storage = SharedPreferencesLocalStorage(
      persistSessionKey: supabasePersistSessionKey(),
    );
    await storage.initialize();
    await storage.persistSession(jsonEncode(session.toJson()));
  }

  void _resumeAuthSession() {
    Supabase.instance.client.auth.startAutoRefresh();
  }

  Future<void> _syncBiometricCredentials() async {
    if (_isLocallySignedOut) return;
    final session = Supabase.instance.client.auth.currentSession;
    if (session != null) {
      await _biometrics.saveSession(session);
    }
  }

  Future<void> _completeSignIn(Session session) async {
    await _persistSupabaseSession(session);
    _resumeAuthSession();
    _markSignedIn();
    _invalidateUserData();
    ref.read(bypassBiometricGateProvider.notifier).enable();
  }

  Future<void> signUp(String email, String password) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await _clearLocalAuthSession();
      final response = await Supabase.instance.client.auth
          .signUp(email: email, password: password);
      final session = response.session ??
          Supabase.instance.client.auth.currentSession;
      if (session != null) {
        await _biometrics.saveSession(session);
        await _completeSignIn(session);
      }
    });
  }

  Future<void> signIn(String email, String password) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await _clearLocalAuthSession();
      final response = await Supabase.instance.client.auth
          .signInWithPassword(email: email, password: password);
      final session = response.session ??
          Supabase.instance.client.auth.currentSession;
      if (session != null) {
        await _biometrics.saveSession(session);
        await _completeSignIn(session);
      }
    });
  }

  /// Restore Supabase session after Face ID / Touch ID (local device auth).
  Future<void> signInWithBiometrics() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await _biometrics.restoreSession();
      final session = Supabase.instance.client.auth.currentSession;
      if (session == null) {
        throw const AuthException(
          'Could not restore your session. Sign in with your password.',
        );
      }
      await _completeSignIn(session);
    });
  }

  /// Local sign-out: clears the active session and cached data. Saves the
  /// session for Face ID so the same account can be restored quickly.
  Future<void> signOut() async {
    final session = Supabase.instance.client.auth.currentSession;
    if (session != null) {
      await _biometrics.saveSession(session);
    }

    await _clearLocalAuthSession();
    _invalidateUserData();
    ref.read(locallySignedOutProvider.notifier).markSignedOut();
    ref.read(bypassBiometricGateProvider.notifier).disable();
  }
}

final authNotifierProvider =
    AsyncNotifierProvider<AuthNotifier, void>(AuthNotifier.new);
