import 'package:flutter/material.dart';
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
      title: 'LMDb',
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
    final cachedSession = Supabase.instance.client.auth.currentSession;
    final hasSession = !locallySignedOut && cachedSession != null;

    return authState.when(
      loading: () {
        if (hasSession) return const HomeScreen();
        return const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        );
      },
      error: (_, __) {
        if (hasSession) return const HomeScreen();
        return const AuthScreen();
      },
      data: (state) {
        if (!locallySignedOut && state.session != null) {
          return const HomeScreen();
        }
        return const AuthScreen();
      },
    );
  }
}
