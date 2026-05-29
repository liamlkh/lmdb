import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'providers/auth_provider.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'widgets/dismiss_keyboard.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  Object? initError;

  try {
    await dotenv.load(fileName: '.env');
    await Supabase.initialize(
      url: dotenv.env['SUPABASE_URL']!,
      anonKey: dotenv.env['SUPABASE_ANON_KEY'] ??
          dotenv.env['SUPABASE_PUBLISHABLE_KEY']!,
    );
  } catch (e, st) {
    initError = e;
    FlutterError.reportError(FlutterErrorDetails(exception: e, stack: st));
  }

  runApp(ProviderScope(child: LmdbApp(initError: initError)));
}

class LmdbApp extends StatelessWidget {
  const LmdbApp({super.key, this.initError});
  final Object? initError;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'lmdb',
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        if (child == null) return const SizedBox.shrink();
        return DismissKeyboard(child: child);
      },
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFE50914),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: initError != null
          ? _ErrorScreen(error: initError!)
          : const _AuthGate(),
    );
  }
}

class _ErrorScreen extends StatelessWidget {
  const _ErrorScreen({required this.error});
  final Object error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.red),
              const SizedBox(height: 16),
              const Text('Startup failed',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              SelectableText(
                error.toString(),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AuthGate extends ConsumerStatefulWidget {
  const _AuthGate();

  @override
  ConsumerState<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends ConsumerState<_AuthGate> {
  @override
  void initState() {
    super.initState();
    ref.read(authNotifierProvider.notifier);
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authStateProvider);
    final locallySignedOut = ref.watch(locallySignedOutProvider);
    final bypassGate = ref.watch(bypassBiometricGateProvider);
    final cachedSession = Supabase.instance.client.auth.currentSession;
    final hasSession = !locallySignedOut && cachedSession != null;

    Widget homeForSession() {
      if (bypassGate) return const HomeScreen();
      return const _BiometricUnlockGate();
    }

    return authState.when(
      loading: () {
        if (hasSession) return homeForSession();
        return const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        );
      },
      error: (_, __) {
        if (hasSession) return homeForSession();
        return const AuthScreen();
      },
      data: (state) {
        if (!locallySignedOut && state.session != null) {
          return homeForSession();
        }
        return const AuthScreen();
      },
    );
  }
}

class _BiometricUnlockGate extends ConsumerStatefulWidget {
  const _BiometricUnlockGate();

  @override
  ConsumerState<_BiometricUnlockGate> createState() =>
      _BiometricUnlockGateState();
}

class _BiometricUnlockGateState extends ConsumerState<_BiometricUnlockGate> {
  bool _checking = true;
  bool _needsUnlock = false;

  @override
  void initState() {
    super.initState();
    _evaluate();
  }

  Future<void> _evaluate() async {
    final biometrics = ref.read(biometricAuthServiceProvider);
    final needsUnlock =
        await biometrics.hasSavedCredentials() &&
        await biometrics.canUseBiometrics();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _needsUnlock = needsUnlock;
    });
    if (needsUnlock) {
      await _unlock();
    }
  }

  Future<void> _unlock() async {
    try {
      final ok = await ref.read(biometricAuthServiceProvider).authenticate();
      if (!mounted) return;
      if (ok) {
        setState(() => _needsUnlock = false);
      }
    } on PlatformException {
      if (!mounted) return;
    }
  }

  Future<void> _signInWithPassword() async {
    await ref.read(authNotifierProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context) {
    if (_checking || _needsUnlock) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.face_rounded, size: 48),
              const SizedBox(height: 16),
              Text(
                _checking ? 'Loading…' : 'Unlock with Face ID',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (_needsUnlock && !_checking) ...[
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _unlock,
                  child: const Text('Try again'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _signInWithPassword,
                  child: const Text('Sign in with password'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return const HomeScreen();
  }
}
