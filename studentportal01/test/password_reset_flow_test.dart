import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

import 'package:student_portal/core/l10n/app_localizations.dart';
import 'package:student_portal/presentation/providers/auth_provider.dart';
import 'package:student_portal/presentation/screens/auth/login_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late String currentMockStatus;
  late String? currentMockNotes;
  late bool mockAccountFound;
  late Map<String, dynamic>? lastCompletedBody;
  late bool acknowledgedCalled;
  late SupabaseClient mockSupabaseClient;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    currentMockStatus = 'pending';
    currentMockNotes = null;
    mockAccountFound = true;
    lastCompletedBody = null;
    acknowledgedCalled = false;

    http.Response jsonResponse(http.Request request, Object body) {
      return http.Response(
        jsonEncode(body),
        200,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }

    Map<String, dynamic> buildCreateRequestPayload() {
      if (!mockAccountFound) {
        return {
          'success': true,
          'request_created': false,
          'status': 'submitted',
          'message': 'Votre demande de réinitialisation a été envoyée.',
        };
      }
      return {
        'success': true,
        'request_created': true,
        'request_id': '11111111-1111-1111-1111-111111111111',
        'reset_token': 'tok_test_1234567890abcdef',
        'status': 'pending',
        'email': 'student@talim.tn',
        'account_linked': true,
      };
    }

    final mockClient = MockClient((request) async {
      final path = request.url.path;

      if (path.endsWith('/rpc/create_password_reset_request')) {
        return jsonResponse(request, buildCreateRequestPayload());
      }

      if (path.endsWith('/rpc/check_password_reset_status')) {
        return jsonResponse(request, {
          'found': true,
          'request_id': '11111111-1111-1111-1111-111111111111',
          'status': currentMockStatus,
          'email': 'student@talim.tn',
          'full_name': 'Aziz Student',
          'admin_notes': currentMockNotes,
          'student_notified': false,
        });
      }

      if (path.endsWith('/rpc/acknowledge_password_reset_notification')) {
        acknowledgedCalled = true;
        return jsonResponse(request, {'success': true});
      }

      if (path.endsWith('/functions/v1/student-password-reset')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (body['action'] == 'create_request') {
          return jsonResponse(request, buildCreateRequestPayload());
        }
        lastCompletedBody = body;
        return jsonResponse(request, {
          'success': true,
          'email': 'student@talim.tn',
        });
      }

      return jsonResponse(request, <String, dynamic>{});
    });

    mockSupabaseClient = SupabaseClient(
      'https://test.supabase.co',
      'test-anon-key',
      httpClient: mockClient,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    currentMockStatus = 'pending';
    currentMockNotes = null;
    mockAccountFound = true;
    lastCompletedBody = null;
    acknowledgedCalled = false;
  });

  Widget buildLoginApp() {
    return ProviderScope(
      overrides: [
        authProvider.overrideWith(
          (ref) => AuthNotifier.testing(supabaseClient: mockSupabaseClient),
        ),
      ],
      child: MaterialApp(
        locale: const Locale('fr'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const LoginScreen(),
      ),
    );
  }

  group('Student interactive password reset flow', () {
    testWidgets(
      'forgot password closes dialog on valid school student request and shows borderless pending banner with reload icon',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(buildLoginApp());
        await tester.pumpAndSettle();

        await tester.tap(find.text('Mot de passe oublié ?'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);

        await tester.enterText(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          ),
          'student@talim.tn',
        );
        await tester.tap(find.text('Envoyer la demande'));
        await tester.pump();
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (find.byType(AlertDialog).evaluate().isEmpty) break;
        }
        await tester.pump(const Duration(milliseconds: 400));

        // Dialog closed after backend confirmation and bottom status SnackBar shown
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(SnackBar), findsOneWidget);

        // Borderless pending banner with reload icon button (no "Vérifier" text button)
        expect(
          find.text('Demande en attente d\'approbation admin'),
          findsOneWidget,
        );
        expect(find.text('Vérifier'), findsNothing);
        expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
        expect(
          find.byKey(const ValueKey('pending_reset_reload_spinner')),
          findsNothing,
        );

        // Tapping reload animates & loads briefly while searching for server status
        await tester.tap(find.byIcon(Icons.refresh_rounded));
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const ValueKey('pending_reset_reload_spinner')),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 800));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('pending_reset_reload_spinner')),
          findsNothing,
        );

        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getString('pending_password_reset_id'),
          '11111111-1111-1111-1111-111111111111',
        );
        expect(
          prefs.getString('pending_password_reset_token'),
          'tok_test_1234567890abcdef',
        );

        // Unmount before pending polling timer stays open
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'forgot password rejects invalid formats (student code / malformed email) and still shows sent confirmation without storing token when formal email does not exist',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        mockAccountFound = false;

        await tester.pumpWidget(buildLoginApp());
        await tester.pumpAndSettle();

        await tester.tap(find.text('Mot de passe oublié ?'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);

        final inputFinder = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );

        // Non-email/non-phone format is blocked locally
        await tester.enterText(inputFinder, 'stu-2026-0001');
        await tester.tap(find.text('Envoyer la demande'));
        await tester.pump();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.text('Email ou numéro de téléphone invalide'), findsOneWidget);

        // Malformed email without TLD is blocked locally
        await tester.enterText(inputFinder, 'user@bad');
        await tester.tap(find.text('Envoyer la demande'));
        await tester.pump();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.text('Email invalide'), findsOneWidget);

        // Formal unknown email sends and still shows generic "request sent" pill without leaking existence
        await tester.enterText(inputFinder, 'wrong@unknown-school.tn');
        await tester.tap(find.text('Envoyer la demande'));
        await tester.pump();
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (find.byType(AlertDialog).evaluate().isEmpty) break;
        }
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.text('Votre demande de réinitialisation a été envoyée à l\'administrateur.'),
          findsOneWidget,
        );

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('pending_password_reset_id'), isNull);
        expect(prefs.getString('pending_password_reset_token'), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'approved request displays password confirmation popup, updates password, and closes popup cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        SharedPreferences.setMockInitialValues({
          'pending_password_reset_id': '11111111-1111-1111-1111-111111111111',
          'pending_password_reset_token': 'tok_test_1234567890abcdef',
          'pending_password_reset_email': 'student@talim.tn',
        });
        currentMockStatus = 'approved';

        await tester.pumpWidget(buildLoginApp());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Demande approuvée !'), findsOneWidget);

        final fields = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );
        expect(fields, findsNWidgets(2));

        // Mismatch shows inline validation error inside popup
        await tester.enterText(fields.at(0), 'NewPass2026!');
        await tester.enterText(fields.at(1), 'Mismatch2026!');
        await tester.tap(find.text('Confirmer'));
        await tester.pump();
        expect(find.text('Les nouveaux mots de passe ne correspondent pas'), findsOneWidget);
        expect(find.byType(AlertDialog), findsOneWidget);

        // Matching >= 8 chars password closes dialog and submits Edge Function
        await tester.enterText(fields.at(1), 'NewPass2026!');
        await tester.tap(find.text('Confirmer'));
        await tester.pump();

        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (find
              .text('Mot de passe mis à jour avec succès!')
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }
        // Finish the 320ms exit zoom animation of the closed dialog.
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(AlertDialog), findsNothing);
        expect(lastCompletedBody, isNotNull);
        expect(lastCompletedBody!['action'], 'complete_reset');
        expect(lastCompletedBody!['new_password'], 'NewPass2026!');
        expect(
          lastCompletedBody!['request_id'],
          '11111111-1111-1111-1111-111111111111',
        );
        expect(lastCompletedBody!['reset_token'], 'tok_test_1234567890abcdef');

        final snackTexts = tester
            .widgetList<Text>(
              find.descendant(
                of: find.byType(SnackBar),
                matching: find.byType(Text),
              ),
            )
            .map((t) => t.data)
            .toList();
        expect(
          find.text('Mot de passe mis à jour avec succès!'),
          findsOneWidget,
          reason: 'Actual SnackBar texts: $snackTexts',
        );
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('pending_password_reset_id'), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'rejected request displays rejection popup with admin reason and acknowledges cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        SharedPreferences.setMockInitialValues({
          'pending_password_reset_id': '11111111-1111-1111-1111-111111111111',
          'pending_password_reset_token': 'tok_test_1234567890abcdef',
          'pending_password_reset_email': 'student@talim.tn',
        });
        currentMockStatus = 'rejected';
        currentMockNotes = 'Veuillez contacter le secrétariat';

        await tester.pumpWidget(buildLoginApp());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Demande refusée'), findsOneWidget);
        expect(
          find.text('Motif: Veuillez contacter le secrétariat'),
          findsOneWidget,
        );

        await tester.tap(find.text('Compris'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.byType(AlertDialog), findsNothing);
        expect(acknowledgedCalled, isTrue);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('pending_password_reset_id'), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}
