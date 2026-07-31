import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/auth/session_controller.dart';
import 'package:krishi_khata/features/auth/ui/sign_in_screen.dart';
import 'package:krishi_khata/l10n/app_localizations.dart';

import 'session_controller_test.dart' show FakeAuthenticator, FakeSyncSession;

Widget _app(SessionController session) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SignInScreen(session: session),
    );

void main() {
  testWidgets('signing in from the screen starts sync', (tester) async {
    final auth = FakeAuthenticator();
    final sync = FakeSyncSession();
    final session = SessionController(auth: auth, sync: sync);

    await tester.pumpWidget(_app(session));

    await tester.enterText(
        find.byKey(const Key('signin-email')), 'shop@example.com');
    await tester.enterText(find.byKey(const Key('signin-password')), 'secret');
    await tester.tap(find.byKey(const Key('signin-submit')));
    await tester.pumpAndSettle();

    expect(auth.signInCalls, 1);
    expect(sync.connectCalls, 1,
        reason: 'the screen must reach connect(), not just authenticate');
    expect(session.needsSignIn, isFalse);
  });

  testWidgets('a failed sign-in shows the reason and does not connect',
      (tester) async {
    final auth = FakeAuthenticator(failWith: Exception('Invalid credentials'));
    final sync = FakeSyncSession();

    await tester.pumpWidget(_app(SessionController(auth: auth, sync: sync)));

    await tester.enterText(
        find.byKey(const Key('signin-email')), 'shop@example.com');
    await tester.enterText(find.byKey(const Key('signin-password')), 'wrong');
    await tester.tap(find.byKey(const Key('signin-submit')));
    await tester.pumpAndSettle();

    expect(sync.connectCalls, 0);
    expect(find.byKey(const Key('signin-error')), findsOneWidget);
    expect(find.textContaining('Invalid credentials'), findsOneWidget);
  });

  testWidgets('empty fields are rejected before any network call',
      (tester) async {
    final auth = FakeAuthenticator();
    await tester.pumpWidget(
        _app(SessionController(auth: auth, sync: FakeSyncSession())));

    await tester.tap(find.byKey(const Key('signin-submit')));
    await tester.pumpAndSettle();

    expect(auth.signInCalls, 0);
    expect(find.byKey(const Key('signin-error')), findsOneWidget);
  });

  testWidgets('"continue offline" leaves the gate without signing in',
      (tester) async {
    final auth = FakeAuthenticator();
    final sync = FakeSyncSession();
    final session = SessionController(auth: auth, sync: sync);

    await tester.pumpWidget(_app(session));
    await tester.tap(find.byKey(const Key('signin-offline')));
    await tester.pumpAndSettle();

    expect(session.needsSignIn, isFalse);
    expect(session.workingOffline, isTrue);
    expect(auth.signInCalls, 0);
    expect(sync.connectCalls, 0);
  });
}
