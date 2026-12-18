import 'package:flutter/material.dart';

import '../controllers/auth_controller.dart';
import '../models/auth_user.dart';
import 'login_screen.dart';

class AuthEntryScreen extends StatefulWidget {
  const AuthEntryScreen({super.key, required this.controller});
  final AuthController controller;

  @override
  State<AuthEntryScreen> createState() => _AuthEntryScreenState();
}

class _AuthEntryScreenState extends State<AuthEntryScreen> {
  UserRole? _role;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final auth = widget.controller;
      if (auth.isBusy && auth.user == null && _role == null) {
        return const Scaffold(
          body: Center(
            child: CircularProgressIndicator(
              semanticsLabel: 'Checking sign-in status',
            ),
          ),
        );
      }
      if (auth.statusError != null && auth.user == null) {
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.cloud_off_outlined, size: 48),
                      const SizedBox(height: 16),
                      Text(
                        'Can’t check your status',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 12),
                      Text(auth.statusError!, textAlign: TextAlign.center),
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: auth.isBusy ? null : auth.retryAuthState,
                        child: const Text('Retry'),
                      ),
                      TextButton(
                        onPressed: auth.isBusy
                            ? null
                            : () {
                                auth.clearError();
                                setState(() => _role = null);
                              },
                        child: const Text('Choose a login option'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }
      final role = _role;
      if (role != null) {
        return LoginScreen(
          controller: auth,
          role: role,
          onBack: () {
            auth.clearError();
            setState(() => _role = null);
          },
        );
      }
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.shopping_cart_outlined,
                      size: 52,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'SmartCart',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Choose how you want to sign in',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (auth.error != null) ...[
                      const SizedBox(height: 16),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          auth.error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 28),
                    FilledButton.icon(
                      onPressed: auth.isBusy
                          ? null
                          : () => setState(() => _role = UserRole.customer),
                      icon: const Icon(Icons.shopping_bag_outlined),
                      label: const Text('Customer Login'),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: auth.isBusy
                          ? null
                          : () => setState(() => _role = UserRole.manager),
                      icon: const Icon(Icons.admin_panel_settings_outlined),
                      label: const Text('Manager Login'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
