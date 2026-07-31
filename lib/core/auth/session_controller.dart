import 'package:flutter/foundation.dart';

import 'auth_service.dart';

/// The auth capability the session wiring needs. Kept as a narrow interface so
/// the "sign in ⇒ start syncing" rule can be tested without a live Supabase.
abstract class Authenticator {
  bool get isSignedIn;
  Future<void> signIn({required String email, required String password});
  Future<void> signOut();
}

/// The sync capability the session wiring needs. [PowerSyncService] implements
/// this; tests substitute a fake to observe [connect].
abstract class SyncSession {
  Future<void> connect();
  Future<void> disconnect();
}

/// [Authenticator] backed by Supabase. Requires `Supabase.initialize` to have
/// run, so it is only constructed when the backend is configured.
class SupabaseAuthenticator implements Authenticator {
  SupabaseAuthenticator([AuthService? auth]) : _auth = auth ?? AuthService();

  final AuthService _auth;

  @override
  bool get isSignedIn => _auth.isSignedIn;

  @override
  Future<void> signIn({required String email, required String password}) =>
      _auth.signInWithPassword(email: email, password: password);

  @override
  Future<void> signOut() => _auth.signOut();
}

/// Owns the one rule that was missing from the app: **sync starts only after a
/// real session exists.** The PowerSync connector reads the Supabase session to
/// authenticate; connecting before sign-in just leaves sync idle forever, which
/// is exactly the state the app shipped in.
///
/// [sync] is null when the backend is not configured ([Env.isConfigured] false).
/// In that case this controller is inert and the app runs fully on local SQLite
/// — offline-first is not conditional on any of this.
class SessionController extends ChangeNotifier {
  SessionController({required this.auth, this.sync});

  /// Local-only session: no backend configured, nothing to sign in to.
  factory SessionController.localOnly() =>
      SessionController(auth: _NullAuthenticator());

  final Authenticator auth;
  final SyncSession? sync;

  /// True when a backend is configured and signing in is meaningful.
  bool get syncAvailable => sync != null;

  bool get isSignedIn => auth.isSignedIn;

  bool _connected = false;

  /// True once [connect] has been issued for the current session.
  bool get isConnected => _connected;

  /// Set when the user explicitly chooses to keep working without signing in.
  bool _workingOffline = false;
  bool get workingOffline => _workingOffline;

  /// The app should show the sign-in gate only when there is something to sign
  /// in to and the user has neither signed in nor opted out.
  bool get needsSignIn => syncAvailable && !isSignedIn && !_workingOffline;

  /// Authenticate, then start syncing. If sign-in throws, [connect] is never
  /// reached — an unauthenticated connect would be a no-op anyway.
  Future<void> signIn({
    required String email,
    required String password,
  }) async {
    await auth.signIn(email: email, password: password);
    await sync?.connect();
    _connected = sync != null;
    _workingOffline = false;
    notifyListeners();
  }

  /// Dismiss the gate and keep working locally. Nothing is disabled: the local
  /// DB is the source of truth, so this is a normal way to run the app.
  void continueOffline() {
    _workingOffline = true;
    notifyListeners();
  }

  Future<void> signOut() async {
    await sync?.disconnect();
    _connected = false;
    await auth.signOut();
    notifyListeners();
  }
}

/// Stand-in used when no backend is configured; signing in is not offered.
class _NullAuthenticator implements Authenticator {
  @override
  bool get isSignedIn => false;

  @override
  Future<void> signIn({required String email, required String password}) async {
    throw StateError('No backend configured — sign-in is unavailable.');
  }

  @override
  Future<void> signOut() async {}
}
