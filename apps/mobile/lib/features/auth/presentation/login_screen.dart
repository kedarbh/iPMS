import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/config/env.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/network/api_exceptions.dart';
import '../../profile/presentation/widgets/change_password_sheet.dart';
import '../providers/auth_provider.dart';
import '../providers/biometric_provider.dart';
import 'widgets/server_settings_sheet.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _showPasswordForm = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_formKey.currentState?.validate() ?? false) {
      ref.read(biometricAuthStateProvider.notifier).clearStatus();
      // On success the app switches to the main screen, which offers to turn
      // on biometric sign-in.
      final email = _emailController.text.trim();
      final password = _passwordController.text;
      await ref.read(authStateProvider.notifier).login(email, password);

      // An administrator-set password has to be replaced before the app can
      // be used: ask for the new one here, then sign in with it.
      final error = ref.read(authStateProvider).error;
      if (error is PasswordChangeRequiredException && mounted) {
        final fresh = await showModalBottomSheet<String>(
          context: context,
          isScrollControlled: true,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          builder: (_) => ChangePasswordSheet(
            forced: true,
            currentPassword: password,
            accessToken: error.accessToken,
          ),
        );
        if (fresh != null && mounted) {
          _passwordController.text = fresh;
          await ref.read(authStateProvider.notifier).login(email, fresh);
        }
      }
    }
  }

  Future<void> _loginWithBiometrics() async {
    final success = await ref
        .read(biometricAuthStateProvider.notifier)
        .authenticateAndLogin();

    if (!success && mounted) {
      // If biometric failed or was cancelled, reveal password form for immediate fallback
      setState(() => _showPasswordForm = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authStateProvider);
    final biometricState = ref.watch(biometricAuthStateProvider);
    final isLoading = authState.isLoading || biometricState.isAuthenticating;

    final errorMessage = isLoading
        ? null
        : authState.hasError
            ? authState.error.toString()
            : biometricState.statusMessage;

    final hasEnrolledBiometric =
        biometricState.isConfigured && biometricState.enrolledUsername != null;

    return Scaffold(
      backgroundColor: AppColors.scaffoldBackground,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Full logo: the sign-in screen is the only place it appears.
                  Center(
                    child: Image.asset(
                      'assets/brand/axiom_logo_stacked.png',
                      width: 220,
                      semanticLabel: 'AXIOM — Engineering Project Assurance Platform',
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Sign in to access your assigned tasks and sites',
                    textAlign: TextAlign.center,
                    style: AppTypography.bodyMedium,
                  ),
                  const SizedBox(height: 32),

                  // Why the last sign-in did not work, above whichever card
                  // is showing, so a failure is never silent.
                  if (errorMessage != null) ...[
                    Container(
                      key: const Key('login-error'),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.statusBlockedBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline, size: 18, color: AppColors.statusBlockedText),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              errorMessage,
                              style: const TextStyle(
                                color: AppColors.statusBlockedText,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Quick Biometric Sign In Card (If Enrolled)
                  if (hasEnrolledBiometric && !_showPasswordForm) ...[
                    Card(
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: const BorderSide(color: Color(0xFFDDD7F7), width: 1.5),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          children: [
                            Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: AppColors.primaryLavenderLight,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: AppColors.primaryLavender,
                                  width: 2,
                                ),
                              ),
                              child: Icon(
                                biometricState.biometricIcon,
                                size: 36,
                                color: AppColors.darkSlate,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              '${biometricState.biometricLabel} Unlock',
                              style: AppTypography.titleLarge,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Enrolled for @${biometricState.enrolledUsername}',
                              style: AppTypography.caption.copyWith(
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 20),

                            SizedBox(
                              width: double.infinity,
                              height: 50,
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.darkSlate,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                icon: biometricState.isAuthenticating
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : Icon(biometricState.biometricIcon, size: 22),
                                label: Text(
                                  biometricState.isAuthenticating
                                      ? 'Verifying ${biometricState.biometricLabel}...'
                                      : 'Sign in with ${biometricState.biometricLabel}',
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                onPressed: isLoading ? null : _loginWithBiometrics,
                              ),
                            ),
                            const SizedBox(height: 12),

                            TextButton.icon(
                              icon: const Icon(Icons.lock_outline, size: 16),
                              label: const Text('Sign in with Password instead'),
                              onPressed: () => setState(() => _showPasswordForm = true),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ] else ...[
                    // Standard Credentials Card
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Email Field
                            Text(
                              'Email',
                              style: AppTypography.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            TextFormField(
                              controller: _emailController,
                              keyboardType: TextInputType.emailAddress,
                              decoration: const InputDecoration(
                                hintText: 'e.g. engineer@ipms.local',
                                prefixIcon: Icon(Icons.mail_outline, size: 20),
                              ),
                              validator: (val) {
                                if (val == null || val.trim().isEmpty) {
                                  return 'Please enter your email';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 20),

                            // Password Field
                            Text(
                              'Password',
                              style: AppTypography.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            TextFormField(
                              controller: _passwordController,
                              obscureText: _obscurePassword,
                              decoration: InputDecoration(
                                hintText: 'Enter your password',
                                prefixIcon: const Icon(Icons.lock_outline, size: 20),
                                suffixIcon: IconButton(
                                  icon: Icon(
                                    _obscurePassword
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                    size: 20,
                                  ),
                                  onPressed: () {
                                    setState(
                                        () => _obscurePassword = !_obscurePassword);
                                  },
                                ),
                              ),
                              validator: (val) {
                                if (val == null || val.isEmpty) {
                                  return 'Please enter your password';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 24),

                            // Submit Button
                            SizedBox(
                              height: 52,
                              child: ElevatedButton(
                                onPressed: isLoading ? null : _submit,
                                child: isLoading
                                    ? const SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.5,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Text('Sign In'),
                              ),
                            ),

                            // Back to Biometric Login (If Enrolled)
                            if (hasEnrolledBiometric) ...[
                              const SizedBox(height: 12),
                              TextButton.icon(
                                icon: Icon(biometricState.biometricIcon, size: 18),
                                label: Text('Unlock with ${biometricState.biometricLabel}'),
                                onPressed: () =>
                                    setState(() => _showPasswordForm = false),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],

                  // Which server this app signs in to, and a way to change it
                  // without rebuilding (e.g. a laptop's address on the LAN).
                  // Not offered in release builds: see AppConfig.serverSwitchEnabled.
                  if (AppConfig.serverSwitchEnabled) ...[
                    const SizedBox(height: 16),
                    TextButton.icon(
                      key: const Key('server-settings'),
                      icon: const Icon(Icons.dns_outlined, size: 16),
                      label: Text(
                        'Server: ${Uri.tryParse(AppConfig.apiBaseUrl)?.authority ?? AppConfig.apiBaseUrl}',
                        style: AppTypography.caption,
                      ),
                      onPressed: isLoading
                          ? null
                          : () async {
                              await ServerSettingsSheet.show(context);
                              if (mounted) setState(() {});
                            },
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
