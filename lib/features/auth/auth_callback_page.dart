import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import '../../core/l10n/app_strings.dart';
import '../landing/landing_providers.dart';
import 'auth_gate.dart' show sessionProfileProvider;

/// Where Google sign-in returns to (/auth/callback).
///
/// It waits until the sign-in session is ready, checks the account
/// belongs to THIS school (the same check every other sign-in uses,
/// via sessionProfileProvider), and sends the person straight to the
/// dashboard for their role - without stopping on the landing page.
/// If anything goes wrong, or no session appears within 10 seconds, it
/// sends them to the normal sign-in page instead of leaving them stuck.
class AuthCallbackPage extends ConsumerStatefulWidget {
  const AuthCallbackPage({super.key});

  @override
  ConsumerState<AuthCallbackPage> createState() => _AuthCallbackPageState();
}

class _AuthCallbackPageState extends ConsumerState<AuthCallbackPage> {
  StreamSubscription? _sub;
  Timer? _timeout;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    final auth = Supabase.instance.client.auth;
    if (auth.currentSession != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _resolve());
      return;
    }
    // The sign-in code in the address is exchanged for a session a
    // moment after the app starts - wait for it.
    _sub = auth.onAuthStateChange.listen((data) {
      if (data.session != null) _resolve();
    });
    _timeout = Timer(const Duration(seconds: 10), _fallback);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _timeout?.cancel();
    super.dispose();
  }

  void _fallback() {
    if (_done || !mounted) return;
    _done = true;
    _sub?.cancel();
    context.go('/sign-in');
  }

  Future<void> _resolve() async {
    if (_done || !mounted) return;
    _done = true;
    _sub?.cancel();
    _timeout?.cancel();
    try {
      final school = await ref.read(landingProvider.future);
      // Re-read the session now that it definitely exists.
      ref.invalidate(sessionProfileProvider(school.schoolId));
      final profile = await ref.read(sessionProfileProvider(school.schoolId).future);
      if (!mounted) return;
      if (profile == null) {
        context.go('/sign-in');
        return;
      }
      switch (profile.role) {
        case 'parent':
          context.go('/parent');
        case 'teacher':
          context.go('/teacher');
        case 'principal':
          context.go('/principal');
        case 'secretary':
          context.go('/secretary');
        case 'proprietor':
          context.go('/proprietor');
        default:
          context.go('/');
      }
    } catch (_) {
      if (mounted) context.go('/sign-in');
    }
  }

  @override
  Widget build(BuildContext context) {
    final fr = AppStrings(ref.watch(activeLocaleProvider)).isFrench;
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(height: 18),
            Text(
              fr ? 'Connexion en cours...' : 'Signing you in...',
              style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}