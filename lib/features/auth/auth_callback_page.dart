import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supa;

import '../../core/l10n/app_strings.dart';
import '../../core/school_color.dart';
import '../landing/landing_model.dart';
import '../landing/landing_providers.dart';
import 'auth_gate.dart' show sessionProfileProvider;

/// Where Google sign-in returns to (/auth/callback).
///
/// It uses the SAME mechanism the landing page already uses to move a
/// signed-in person on (watching sessionProfileProvider, which re-runs
/// whenever Supabase finishes the sign-in), so it cannot get stuck on a
/// path the rest of the app does not. On top of that it never waits
/// forever: after a few seconds it says so, and after 16 seconds it
/// hands over to the landing page (which already forwards a signed-in
/// person to their dashboard) or the sign-in page.
class AuthCallbackPage extends ConsumerStatefulWidget {
  const AuthCallbackPage({super.key});

  @override
  ConsumerState<AuthCallbackPage> createState() => _AuthCallbackPageState();
}

class _AuthCallbackPageState extends ConsumerState<AuthCallbackPage> {
  static const _slowAfter = Duration(seconds: 7);
  static const _giveUpAfter = Duration(seconds: 16);

  StreamSubscription? _sub;
  Timer? _slowTimer;
  Timer? _giveUpTimer;
  Timer? _noAccountTimer;

  bool _sawSession = false; // a Google session has been established
  bool _slow = false;
  bool _navigated = false; // we are leaving (or have left) this page
  bool _noAccount = false; // signed in with Google, but no account here

  @override
  void initState() {
    super.initState();
    final auth = supa.Supabase.instance.client.auth;
    _sawSession = auth.currentSession != null;
    _sub = auth.onAuthStateChange.listen((data) {
      if (data.session != null && !_sawSession && mounted) {
        setState(() => _sawSession = true);
      }
    });
    _slowTimer = Timer(_slowAfter, () {
      if (mounted && !_navigated && !_noAccount) setState(() => _slow = true);
    });
    _giveUpTimer = Timer(_giveUpAfter, _giveUp);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _slowTimer?.cancel();
    _giveUpTimer?.cancel();
    _noAccountTimer?.cancel();
    super.dispose();
  }

  /// Nothing resolved in time. The landing page already forwards a
  /// signed-in person to their dashboard, so hand over to it; with no
  /// session at all, the sign-in page is the honest place to be.
  void _giveUp() {
    if (!mounted || _navigated || _noAccount) return;
    _navigated = true;
    context.go(_sawSession ? '/' : '/sign-in');
  }

  void _go(String role) {
    if (_navigated) return;
    _navigated = true;
    _slowTimer?.cancel();
    _giveUpTimer?.cancel();
    _noAccountTimer?.cancel();
    final route = switch (role) {
      'parent' => '/parent',
      'teacher' => '/teacher',
      'principal' => '/principal',
      'secretary' => '/secretary',
      'proprietor' => '/proprietor',
      _ => '/',
    };
    // Show the "ready" state for a beat so the page does not just flash.
    if (mounted) setState(() {});
    Future.delayed(const Duration(milliseconds: 550), () {
      if (mounted) context.go(route);
    });
  }

  /// A session exists but sessionProfileProvider says "no profile here"
  /// (it also signs that session out). Wait a moment before believing
  /// it - the very first evaluation can run a beat before the session
  /// is ready.
  void _maybeNoAccount(String schoolId) {
    if (_noAccountTimer != null || _noAccount || _navigated) return;
    _noAccountTimer = Timer(const Duration(milliseconds: 1500), () {
      _noAccountTimer = null;
      if (!mounted || _navigated) return;
      final again = ref.read(sessionProfileProvider(schoolId));
      if (again.hasValue && again.value == null) {
        _giveUpTimer?.cancel();
        _slowTimer?.cancel();
        setState(() => _noAccount = true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final locale = ref.watch(activeLocaleProvider);
    final fr = AppStrings(locale).isFrench;
    final landing = ref.watch(landingProvider);

    return landing.when(
      loading: () => _frame(context, school: null, fr: fr, profileFound: false, profileState: 'loading school'),
      error: (e, _) => _frame(
        context,
        school: null,
        fr: fr,
        profileFound: false,
        profileState: 'school unavailable',
        forceSlow: true,
      ),
      data: (school) {
        final sessionAsync = ref.watch(sessionProfileProvider(school.schoolId));
        final profile = sessionAsync.valueOrNull;

        if (profile != null) {
          final role = profile.role;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _go(role);
          });
        } else if (sessionAsync.hasValue && _sawSession) {
          _maybeNoAccount(school.schoolId);
        }

        final state = profile != null
            ? 'profile found'
            : sessionAsync.isLoading
                ? 'checking profile'
                : 'no profile yet';
        return _frame(context, school: school, fr: fr, profileFound: profile != null, profileState: state);
      },
    );
  }

  // ------------------------------------------------------------
  // VIEW
  // ------------------------------------------------------------

  Widget _frame(
    BuildContext context, {
    required LandingModel? school,
    required bool fr,
    required bool profileFound,
    required String profileState,
    bool forceSlow = false,
  }) {
    String t(String en, String frText) => fr ? frText : en;

    ThemeData theme;
    if (school != null) {
      final primary = parseSchoolColor(school.primaryColor, debugLabel: 'AuthCallback primary');
      final secondary = parseSchoolColor(school.secondaryColor, debugLabel: 'AuthCallback secondary');
      theme = ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: primary, primary: primary, secondary: secondary),
      );
    } else {
      theme = Theme.of(context);
    }
    final scheme = theme.colorScheme;

    final slow = (_slow || forceSlow) && !_navigated && !_noAccount;

    final String title;
    final String subtitle;
    if (_noAccount) {
      title = t('We couldn\'t find your account', 'Nous n\'avons pas trouvé votre compte');
      subtitle = school != null
          ? t(
              'There is no account for this Google address at ${school.schoolName}. Create an account first, or sign in with your email and password.',
              'Aucun compte n\'existe pour cette adresse Google à ${school.schoolName}. Créez d\'abord un compte, ou connectez-vous avec votre e-mail et mot de passe.')
          : t('There is no account for this Google address here.', 'Aucun compte n\'existe pour cette adresse Google ici.');
    } else if (_navigated) {
      title = t('You\'re in', 'Vous êtes connecté');
      subtitle = t('Opening your dashboard...', 'Ouverture de votre tableau de bord...');
    } else if (slow) {
      title = t('Taking a little longer than usual', 'Cela prend un peu plus de temps');
      subtitle = t(
        'Your connection may be slow. We are still working on it - please keep this page open.',
        'Votre connexion est peut-être lente. Nous continuons - veuillez garder cette page ouverte.');
    } else {
      title = t('Signing you in', 'Connexion en cours');
      subtitle = t('Securely opening your account...', 'Ouverture sécurisée de votre compte...');
    }

    final step1 = _sawSession ? _CbStepState.done : _CbStepState.active;
    final step2 = profileFound
        ? _CbStepState.done
        : (_sawSession ? _CbStepState.active : _CbStepState.todo);
    final step3 = _navigated ? _CbStepState.active : _CbStepState.todo;

    return Theme(
      data: theme,
      child: Scaffold(
        body: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                scheme.primary.withValues(alpha: 0.06),
                scheme.secondary.withValues(alpha: 0.10),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 500),
                    curve: Curves.easeOutCubic,
                    builder: (context, v, child) => Opacity(
                      opacity: v,
                      child: Transform.translate(offset: Offset(0, (1 - v) * 16), child: child),
                    ),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(28, 32, 28, 28),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 40,
                            offset: const Offset(0, 20),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(child: _CbBadge(logoUrl: school?.logoUrl ?? '', active: !_noAccount && !_navigated)),
                          if (school != null) ...[
                            const SizedBox(height: 14),
                            Text(
                              school.schoolName,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                            ),
                          ],
                          const SizedBox(height: 18),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 280),
                            child: Column(
                              key: ValueKey('$_noAccount-$_navigated-$slow'),
                              children: [
                                Text(
                                  title,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  subtitle,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
                                ),
                              ],
                            ),
                          ),
                          if (!_noAccount) ...[
                            const SizedBox(height: 24),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(20),
                              child: LinearProgressIndicator(
                                minHeight: 5,
                                value: _navigated ? 1 : null,
                              ),
                            ),
                            const SizedBox(height: 22),
                            _CbStep(label: t('Google account verified', 'Compte Google vérifié'), state: step1),
                            _CbStep(label: t('Finding your profile', 'Recherche de votre profil'), state: step2),
                            _CbStep(label: t('Opening your dashboard', 'Ouverture du tableau de bord'), state: step3, last: true),
                          ],
                          if (slow) ...[
                            const SizedBox(height: 22),
                            FilledButton(
                              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                              onPressed: () {
                                _navigated = true;
                                context.go('/');
                              },
                              child: Text(t('Continue', 'Continuer')),
                            ),
                            const SizedBox(height: 6),
                            TextButton(
                              onPressed: () {
                                _navigated = true;
                                context.go('/sign-in');
                              },
                              child: Text(t('Back to sign in', 'Retour à la connexion')),
                            ),
                          ],
                          if (_noAccount) ...[
                            const SizedBox(height: 22),
                            FilledButton(
                              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                              onPressed: () => context.go('/sign-up'),
                              child: Text(t('Create an account', 'Créer un compte')),
                            ),
                            const SizedBox(height: 6),
                            TextButton(
                              onPressed: () => context.go('/sign-in'),
                              child: Text(t('Back to sign in', 'Retour à la connexion')),
                            ),
                          ],
                          if (slow || _noAccount) ...[
                            const SizedBox(height: 14),
                            // For support: tells us exactly where it paused.
                            Text(
                              '${t('Details', 'Détails')}: ${_sawSession ? t('Google session ready', 'session Google prête') : t('waiting for Google session', 'en attente de la session Google')} · $profileState',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(color: scheme.outline, fontSize: 11),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// School logo (or a school icon) with a soft pulsing ring while working.
class _CbBadge extends StatefulWidget {
  final String logoUrl;
  final bool active;
  const _CbBadge({required this.logoUrl, required this.active});

  @override
  State<_CbBadge> createState() => _CbBadgeState();
}

class _CbBadgeState extends State<_CbBadge> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2000))..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 112,
      height: 112,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = _c.value;
          return Stack(
            alignment: Alignment.center,
            children: [
              if (widget.active)
                Opacity(
                  opacity: (1 - t) * 0.35,
                  child: Container(
                    width: 76 + 36 * t,
                    height: 76 + 36 * t,
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: scheme.primary, width: 2)),
                  ),
                ),
              Container(
                width: 76,
                height: 76,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                  border: Border.all(color: scheme.primary.withValues(alpha: 0.18)),
                ),
                child: widget.logoUrl.isNotEmpty
                    ? Image.network(
                        widget.logoUrl,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => Icon(Icons.school_rounded, size: 34, color: scheme.primary),
                      )
                    : Icon(Icons.school_rounded, size: 34, color: scheme.primary),
              ),
            ],
          );
        },
      ),
    );
  }
}

enum _CbStepState { done, active, todo }

class _CbStep extends StatelessWidget {
  final String label;
  final _CbStepState state;
  final bool last;
  const _CbStep({required this.label, required this.state, this.last = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 10),
      child: Row(
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: switch (state) {
                _CbStepState.done => Icon(Icons.check_circle_rounded, key: const ValueKey('d'), size: 22, color: scheme.primary),
                _CbStepState.active => Padding(
                    key: const ValueKey('a'),
                    padding: const EdgeInsets.all(3),
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: scheme.primary),
                  ),
                _CbStepState.todo => Icon(Icons.radio_button_unchecked_rounded, key: const ValueKey('t'), size: 22, color: scheme.outlineVariant),
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: state == _CbStepState.active ? FontWeight.w700 : FontWeight.w500,
                color: state == _CbStepState.todo ? scheme.onSurfaceVariant : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}