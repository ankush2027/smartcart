import '../models/auth_user.dart';

/// App-level authentication contract; no Firebase types cross this boundary.
abstract interface class AuthRepository {
  AuthUser? get currentUser;
  Future<AuthUser> signIn({required String email, required String password});
  Future<void> signOut();
}

/// Registration uses the same authenticated session and server-issued roles.
abstract interface class CustomerRegistration {
  Future<AuthUser> signUp({
    required String fullName,
    required String email,
    required String password,
  });

  /// Idempotently provisions the currently authenticated customer in backend
  /// storage. Failure must not invalidate Firebase authentication.
  Future<void> ensureCustomerRegistered();
}

class AuthFailure implements Exception {
  const AuthFailure([this.message = 'Unable to sign in. Please try again.']);

  final String message;
}

/// Optional live session capability (including the initial restored session).
abstract interface class AuthStateSource {
  Stream<AuthUser?> get authStateChanges;
  Future<void> retryAuthState();
}
