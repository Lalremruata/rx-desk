import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/widgets/widgets.dart';
import 'package:rx_desk/features/backup/application/backup_service.dart';
import 'package:rx_desk/features/backup/application/drive_sync.dart';
import 'package:rx_desk/features/backup/data/secret_store.dart';
import 'package:rx_desk/features/settings/application/app_settings.dart';
import 'package:rx_desk/features/settings/application/settings_providers.dart';
import 'package:rx_desk/features/staff/application/session.dart';

import '../helpers/fake_drive.dart';
import '../helpers/pump_app.dart';
import '../helpers/test_db.dart';

class _NoSwap implements DatabaseSwapper {
  @override
  Future<void> replaceWith(Uint8List dbBytes) async {}
}

/// Lets real async work (isolates, SQLite) and fake-zone timers both make
/// progress until [until] holds (or a few rounds pass), then rebuilds.
Future<void> _work(WidgetTester tester, {bool Function()? until}) async {
  for (var i = 0; i < 150; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
    if (until == null ? i >= 3 : until()) break;
  }
  await settle(tester);
}

Finder _field(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText));

AppButton _button(WidgetTester tester, String key) => tester.widget<AppButton>(find.byKey(ValueKey(key)));

void main() {
  setUpAll(setUpFormatting);
  const tall = Size(1440, 2000);

  testWidgets('without OAuth keys the Drive card says it is not set up', (tester) async {
    await pumpApp(tester, size: tall, location: '/backup', overrides: [driveAuthProvider.overrideWithValue(null)]);
    expect(find.text('Google Drive'), findsOneWidget);
    expect(find.textContaining('not set up in this build'), findsOneWidget);
    expect(find.text('On this device'), findsOneWidget);
  });

  testWidgets('connect → set password → back up now → last Drive backup shown', (tester) async {
    final fake = FakeDrive();
    final auth = FakeAuth(fake)..email = null;
    final secrets = MemorySecretStore();
    late AppDatabase database;
    await pumpApp(
      tester,
      size: tall,
      location: '/backup',
      setUpDb: (d) async {
        database = d;
        await addMed(d);
      },
      overrides: [
        driveAuthProvider.overrideWithValue(auth),
        secretStoreProvider.overrideWithValue(secrets),
        backupServiceProvider.overrideWith(
          (ref) => BackupService(database, () => testNow, () => ref.read(settingsProvider), _NoSwap.new, iterations: 1000),
        ),
      ],
    );
    await _work(tester);

    await tester.tap(find.byKey(const ValueKey('drive-connect')));
    await _work(tester);
    expect(find.text('Connected as counter@example.com'), findsOneWidget);
    expect(find.text('Device + Drive'), findsOneWidget);
    expect(find.textContaining('Set a Drive backup password'), findsOneWidget);
    expect(_button(tester, 'drive-backup-now').onPressed, isNull, reason: 'no password yet');

    await tester.tap(find.byKey(const ValueKey('drive-password')));
    await settle(tester);
    await tester.enterText(_field('drive-password-field'), 'counter-2026');
    await tester.enterText(_field('drive-password-confirm'), 'counter-2026');
    await tester.pump();
    await tester.tap(find.text('Save password'));
    await _work(tester);
    expect(secrets.values[DriveSync.passwordKey], 'counter-2026');
    expect(find.textContaining('Set a Drive backup password'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('drive-backup-now')));
    await _work(tester, until: () => fake.backups.isNotEmpty);
    await _work(tester);
    expect(fake.backups, hasLength(1));
    expect(find.textContaining('Last Drive backup Today'), findsOneWidget);
    expect(find.text('Drive'), findsOneWidget, reason: 'history row badge');
  });

  testWidgets('a cashier cannot connect Drive', (tester) async {
    await pumpApp(
      tester,
      size: tall,
      location: '/backup',
      session: const SessionUser(name: 'Cashier', role: StaffRole.cashier),
      overrides: [
        driveAuthProvider.overrideWithValue(FakeAuth(FakeDrive())..email = null),
        secretStoreProvider.overrideWithValue(MemorySecretStore()),
      ],
    );
    await _work(tester);
    expect(find.text('Your role can’t manage backups.'), findsOneWidget);
    expect(_button(tester, 'drive-connect').onPressed, isNull);
  });
}
