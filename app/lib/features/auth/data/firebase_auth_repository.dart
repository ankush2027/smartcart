import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';

import '../models/auth_user.dart';
import 'auth_repository.dart';

/// Roles originate exclusively in Firebase-issued token claims.
class FirebaseAuthRepository
    implements AuthRepository, AuthStateSource, CustomerRegistration {
  FirebaseAuthRepository({
    FirebaseAuth? firebaseAuth,
    Future<void> Function(User)? registerCustomer,
  }) : _auth = firebaseAuth ?? FirebaseAuth.instance,
       // Keep the public constructor argument while retaining a private field.
       // ignore: prefer_initializing_formals
       _registerCustomer = registerCustomer {
    _states = StreamController<AuthUser?>.broadcast(onListen: _start);
  }

  final FirebaseAuth _auth;
  final Future<void> Function(User)? _registerCustomer;
  late final StreamController<AuthUser?> _states;
  StreamSubscription<User?>? _subscription;
  AuthUser? _user;
  int _generation = 0;
  bool _operation = false;
  bool _disposed = false;

  @override
  AuthUser? get currentUser => _user;

  @override
  Stream<AuthUser?> get authStateChanges => _states.stream;

  void _start() {
    _subscription ??= _auth.idTokenChanges().listen(
      _onTokenChanged,
      onError: (Object error) {
        if (_operation || _disposed) return;
        _states.addError(_failure(error));
      },
    );
  }

  Future<AuthUser> _mapUser(User user, {bool forceRefresh = false}) async {
    final token = await user.getIdTokenResult(forceRefresh);
    return AuthUser(
      uid: user.uid,
      role: token.claims?['role'] == 'manager'
          ? UserRole.manager
          : UserRole.customer,
    );
  }

  Future<void> _onTokenChanged(User? user) async {
    if (_operation || _disposed) return;
    final generation = ++_generation;
    // On startup, stay in the resolving/loading state until the persisted
    // Firebase user's role claim is available. Clear only on logout or an
    // actual account switch, avoiding a login-screen flash during restore.
    if (user == null) {
      _publish(null);
      return;
    }
    if (_user != null && user.uid != _user!.uid) _publish(null);
    try {
      final mapped = await _mapUser(user);
      if (!_disposed &&
          generation == _generation &&
          _auth.currentUser?.uid == user.uid) {
        _publish(mapped);
      }
    } catch (error) {
      // A token/status lookup failure is recoverable. Keep Firebase signed in
      // and let the auth gate show a retry state instead of bouncing to login.
      if (!_disposed && generation == _generation) {
        _states.addError(_failure(error));
      }
    }
  }

  @override
  Future<void> retryAuthState() async {
    if (_disposed) return;
    await _onTokenChanged(_auth.currentUser);
  }

  void _publish(AuthUser? user) {
    if (_disposed) return;
    _user = user;
    _states.add(user);
  }

  @override
  Future<AuthUser> signIn({
    required String email,
    required String password,
  }) async {
    _operation = true;
    final generation = ++_generation;
    _publish(null);
    try {
      if (_auth.currentUser != null) await _auth.signOut();
      final credential = await _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final firebaseUser = credential.user;
      if (firebaseUser == null) throw const AuthFailure();
      final user = await _mapUser(firebaseUser, forceRefresh: true);
      if (_disposed ||
          generation != _generation ||
          _auth.currentUser?.uid != user.uid) {
        throw const AuthFailure('Please sign in again.');
      }
      _publish(user);
      return user;
    } catch (error) {
      _publish(null);
      // No backend registration is performed here. A network problem in the
      // backend therefore cannot clear or sign out a valid Firebase session.
      throw _failure(error);
    } finally {
      _operation = false;
    }
  }

  @override
  Future<AuthUser> signUp({
    required String fullName,
    required String email,
    required String password,
  }) async {
    if (fullName.trim().isEmpty) {
      throw const AuthFailure('Please enter your full name.');
    }
    _operation = true;
    final generation = ++_generation;
    _publish(null);
    try {
      if (_auth.currentUser != null) await _auth.signOut();
      final credential = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final firebaseUser = credential.user;
      if (firebaseUser == null) throw const AuthFailure();
      // Display-name persistence is helpful but must not discard a newly
      // created Firebase account when the profile update is temporarily down.
      try {
        await firebaseUser.updateDisplayName(fullName.trim());
      } catch (_) {}
      final user = await _mapUser(firebaseUser);
      if (user.role != UserRole.customer) {
        throw const AuthFailure('New accounts can only use customer access.');
      }
      if (_disposed ||
          generation != _generation ||
          _auth.currentUser?.uid != user.uid) {
        throw const AuthFailure('Please sign in again.');
      }
      _publish(user);
      return user;
    } catch (error) {
      _publish(null);
      throw _failure(error);
    } finally {
      _operation = false;
    }
  }

  @override
  Future<void> ensureCustomerRegistered() async {
    final user = _auth.currentUser;
    if (user == null) throw const AuthFailure('Please sign in again.');
    final mapped = await _mapUser(user);
    if (mapped.role != UserRole.customer) {
      throw const AuthFailure('Only customer accounts can be registered here.');
    }
    final register = _registerCustomer;
    if (register == null) {
      throw const AuthFailure(
        'Customer service is not configured for this app.',
      );
    }
    await register(user);
  }

  @override
  Future<void> signOut() async {
    _operation = true;
    _generation++;
    try {
      await _auth.signOut();
      _publish(null);
    } catch (_) {
      throw const AuthFailure('Unable to sign out. Please try again.');
    } finally {
      _operation = false;
    }
  }

  static AuthFailure _failure(Object error) {
    if (error is AuthFailure) return error;
    final code = error is FirebaseAuthException ? error.code : null;
    return AuthFailure(switch (code) {
      'invalid-credential' ||
      'wrong-password' ||
      'invalid-login-credentials' => 'Incorrect email or password.',
      'user-not-found' => 'No account was found for this email. Check the address or create a customer account.',
      'invalid-email' => 'Please enter a valid email address.',
      'email-already-in-use' =>
        'This email is already registered. Log in instead.',
      'weak-password' =>
        'Choose a stronger password that meets the account password policy.',
      'operation-not-allowed' =>
        'Email and password sign-in is not enabled for this Firebase project.',
      'user-token-expired' ||
      'invalid-user-token' => 'Your session expired. Please log in again.',
      'user-disabled' => 'This account has been disabled.',
      'network-request-failed' =>
        'Network unavailable. Check your connection and try again.',
      'too-many-requests' => 'Too many attempts. Please try again later.',
      _ =>
        'Unable to check your account status. Check your connection and retry.',
    });
  }

  void dispose() {
    _disposed = true;
    _generation++;
    _subscription?.cancel();
    _states.close();
  }
}
