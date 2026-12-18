import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/auth_repository.dart';
import '../models/auth_user.dart';

class AuthController extends ChangeNotifier {
  AuthController(this._repository) : _user = _repository.currentUser {
    if (_repository is AuthStateSource) {
      _busy = true;
      _subscription = (_repository as AuthStateSource).authStateChanges.listen(
        (user) {
          if (_disposed || _operation) return;
          _user = user;
          _busy = false;
          _error = null;
          _statusError = null;
          notifyListeners();
          if (user?.role == UserRole.customer) {
            unawaited(_ensureCustomerRegistered(user!.uid));
          }
        },
        onError: (Object error) {
          if (_disposed || _operation) return;
          _busy = false;
          _statusError = error is AuthFailure ? error.message : 'Unable to check your account status. Check your connection and retry.';
          notifyListeners();
        },
      );
    }
  }

  StreamSubscription<AuthUser?>? _subscription;
  bool _operation = false;
  final AuthRepository _repository;
  AuthUser? _user;
  bool _busy = false;
  bool _registeringCustomer = false;
  bool _disposed = false;
  String? _error;
  String? _statusError;
  String? _registrationError;
  String? _registeredCustomerUid;

  AuthUser? get user => _user;
  bool get isBusy => _busy;
  bool get isRegisteringCustomer => _registeringCustomer;
  String? get error => _error;
  String? get statusError => _statusError;
  String? get registrationError => _registrationError;
  bool get supportsRegistration => _repository is CustomerRegistration;

  void clearError() {
    if (_busy || _disposed) return;
    _error = null;
    _statusError = null;
    notifyListeners();
  }

  Future<void> retryAuthState() async {
    if (_busy || _disposed) return;
    final source = _repository;
    if (source is! AuthStateSource) {
      _statusError = null;
      notifyListeners();
      return;
    }
    _busy = true;
    _statusError = null;
    notifyListeners();
    try {
      await (source as AuthStateSource).retryAuthState();
      _user = _repository.currentUser;
      _statusError = null;
    } catch (error) {
      _statusError = error is AuthFailure ? error.message : 'Unable to check your account status. Check your connection and retry.';
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> signUp({
    required String fullName,
    required String email,
    required String password,
  }) async {
    if (_busy || _disposed || !supportsRegistration) return;
    _busy = true;
    _operation = true;
    _user = null;
    _error = null;
    _statusError = null;
    _registrationError = null;
    notifyListeners();
    try {
      final registration = _repository as CustomerRegistration;
      final user = await registration.signUp(
        fullName: fullName.trim(),
        email: email.trim(),
        password: password,
      );
      if (user.role != UserRole.customer) {
        throw const AuthFailure('New accounts can only use customer access.');
      }
      _user = user;
      await _ensureCustomerRegistered(user.uid);
    } catch (error) {
      _user = null;
      _error = error is AuthFailure
          ? error.message
          : 'Unable to create your account. Please try again.';
    } finally {
      _operation = false;
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> signIn({
    required String email,
    required String password,
    UserRole? expectedRole,
  }) async {
    if (_busy || _disposed) return;
    _busy = true;
    _operation = true;
    _error = null;
    _statusError = null;
    _registrationError = null;
    _user = null;
    notifyListeners();
    try {
      final user = await _repository.signIn(
        email: email.trim(),
        password: password,
      );
      if (expectedRole != null && user.role != expectedRole) {
        try {
          await _repository.signOut();
        } catch (_) {}
        throw AuthFailure(
          'This account does not have ${expectedRole.label} access. Choose the matching login option.',
        );
      }
      _user = user;
      if (user.role == UserRole.customer) {
        await _ensureCustomerRegistered(user.uid);
      }
    } catch (error) {
      _user = null;
      _error = error is AuthFailure
          ? error.message
          : 'Unable to sign in. Please try again.';
    } finally {
      _operation = false;
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _ensureCustomerRegistered(String uid) async {
    final registration = _repository;
    if (registration is! CustomerRegistration ||
        _user?.uid != uid ||
        _registeredCustomerUid == uid ||
        _registeringCustomer) {
      return;
    }
    _registeringCustomer = true;
    _registrationError = null;
    if (!_disposed) notifyListeners();
    try {
      await (registration as CustomerRegistration).ensureCustomerRegistered();
      if (_user?.uid == uid) {
        _registrationError = null;
        _registeredCustomerUid = uid;
      }
    } catch (error) {
      if (_user?.uid == uid) {
        _registrationError = error is AuthFailure ? error.message : 'Customer account setup failed. Your sign-in is still active; retry setup.';
      }
    } finally {
      _registeringCustomer = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> retryCustomerRegistration() async {
    final user = _user;
    if (user == null ||
        user.role != UserRole.customer ||
        _registeringCustomer ||
        _disposed) {
      return;
    }
    await _ensureCustomerRegistered(user.uid);
  }

  Future<void> signOut() async {
    if (_busy || _disposed) return;
    _busy = true;
    _operation = true;
    _error = null;
    notifyListeners();
    try {
      await _repository.signOut();
      _user = null;
      _registrationError = null;
    } catch (_) {
      _error = 'Unable to sign out. Please try again.';
    } finally {
      _operation = false;
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    super.dispose();
  }
}
