import '../models/auth_user.dart';
import 'auth_repository.dart';

/// Demo only: accepts form input, stores no credentials, and resets on restart.
class InMemoryAuthRepository implements AuthRepository {
  InMemoryAuthRepository({this.delay = const Duration(milliseconds: 400)});

  final Duration delay;
  AuthUser? _currentUser;

  @override
  AuthUser? get currentUser => _currentUser;

  @override
  Future<AuthUser> signIn({
    required String email,
    required String password,
  }) async {
    _currentUser = null;
    await Future<void>.delayed(delay);
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email.trim()) ||
        password.trim().isEmpty) {
      throw const AuthFailure();
    }
    return _currentUser = const AuthUser(
      uid: 'demo-user',
      role: UserRole.customer,
    );
  }

  @override
  Future<void> signOut() async {
    await Future<void>.delayed(delay);
    _currentUser = null;
  }
}
