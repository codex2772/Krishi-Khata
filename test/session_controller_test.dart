import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/auth/session_controller.dart';

/// Records what the session wiring asked of it.
class FakeAuthenticator implements Authenticator {
  FakeAuthenticator({this.failWith});

  final Object? failWith;
  int signInCalls = 0;
  int signOutCalls = 0;
  bool _signedIn = false;

  @override
  bool get isSignedIn => _signedIn;

  @override
  Future<void> signIn({required String email, required String password}) async {
    signInCalls++;
    if (failWith != null) throw failWith!;
    _signedIn = true;
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
    _signedIn = false;
  }
}

class FakeSyncSession implements SyncSession {
  int connectCalls = 0;
  int disconnectCalls = 0;

  @override
  Future<void> connect() async => connectCalls++;

  @override
  Future<void> disconnect() async => disconnectCalls++;
}

void main() {
  group('SessionController — sync starts only after a real session', () {
    test('connect() IS invoked on successful sign-in', () async {
      final auth = FakeAuthenticator();
      final sync = FakeSyncSession();
      final session = SessionController(auth: auth, sync: sync);

      expect(sync.connectCalls, 0, reason: 'must not connect before sign-in');

      await session.signIn(email: 'shop@example.com', password: 'secret');

      expect(auth.signInCalls, 1);
      expect(sync.connectCalls, 1, reason: 'sign-in must start sync');
      expect(session.isConnected, isTrue);
      expect(session.isSignedIn, isTrue);
    });

    test('connect() is NOT invoked when sign-in fails', () async {
      final auth = FakeAuthenticator(failWith: Exception('bad password'));
      final sync = FakeSyncSession();
      final session = SessionController(auth: auth, sync: sync);

      await expectLater(
        session.signIn(email: 'shop@example.com', password: 'wrong'),
        throwsA(isA<Exception>()),
      );

      expect(auth.signInCalls, 1);
      expect(sync.connectCalls, 0,
          reason: 'an unauthenticated connect would sit idle forever');
      expect(session.isConnected, isFalse);
    });

    test('sign-in notifies listeners so the gate can close', () async {
      final session =
          SessionController(auth: FakeAuthenticator(), sync: FakeSyncSession());
      var notifications = 0;
      session.addListener(() => notifications++);

      await session.signIn(email: 'a@b.c', password: 'x');

      expect(notifications, greaterThan(0));
      expect(session.needsSignIn, isFalse);
    });

    test('signing out disconnects before clearing the session', () async {
      final auth = FakeAuthenticator();
      final sync = FakeSyncSession();
      final session = SessionController(auth: auth, sync: sync);
      await session.signIn(email: 'a@b.c', password: 'x');

      await session.signOut();

      expect(sync.disconnectCalls, 1);
      expect(auth.signOutCalls, 1);
      expect(session.isConnected, isFalse);
      expect(session.isSignedIn, isFalse);
    });
  });

  group('Offline-first is never gated on auth', () {
    test('local-only session never asks anyone to sign in', () {
      final session = SessionController.localOnly();

      expect(session.syncAvailable, isFalse);
      expect(session.needsSignIn, isFalse,
          reason: 'no backend configured ⇒ no sign-in wall');
      expect(session.isConnected, isFalse);
    });

    test('"continue offline" dismisses the gate without signing in', () {
      final auth = FakeAuthenticator();
      final sync = FakeSyncSession();
      final session = SessionController(auth: auth, sync: sync);

      expect(session.needsSignIn, isTrue);
      session.continueOffline();

      expect(session.needsSignIn, isFalse);
      expect(session.workingOffline, isTrue);
      expect(auth.signInCalls, 0);
      expect(sync.connectCalls, 0);
    });

    test('a configured backend still requires sign-in before syncing', () {
      final session =
          SessionController(auth: FakeAuthenticator(), sync: FakeSyncSession());

      expect(session.syncAvailable, isTrue);
      expect(session.needsSignIn, isTrue);
    });
  });
}
