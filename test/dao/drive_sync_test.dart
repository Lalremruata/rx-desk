import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/db_provider.dart';
import 'package:rx_desk/core/db/migrations.dart';
import 'package:rx_desk/features/backup/application/backup_format.dart';
import 'package:rx_desk/features/backup/application/backup_service.dart';
import 'package:rx_desk/features/backup/application/drive_sync.dart';
import 'package:rx_desk/features/backup/data/drive_auth.dart';
import 'package:rx_desk/features/backup/data/secret_store.dart';
import 'package:rx_desk/features/settings/application/app_settings.dart';
import 'package:rx_desk/features/settings/application/settings_providers.dart';
import 'package:rx_desk/features/staff/application/session.dart';

import '../helpers/fake_drive.dart';
import '../helpers/test_db.dart';

class _NoSwap implements DatabaseSwapper {
  @override
  Future<void> replaceWith(Uint8List dbBytes) async {}
}

void main() {
  late AppDatabase db;
  late FakeDrive fake;
  late FakeAuth auth;
  late MemorySecretStore secrets;
  late ProviderContainer c;
  DriveSync sync() => c.read(driveSyncProvider.notifier);
  DriveState st() => c.read(driveSyncProvider);

  ProviderContainer make({SessionUser? user = const SessionUser(name: 'Owner', role: StaffRole.owner), FakeAuth? withAuth}) {
    final container = ProviderContainer(
      retry: (count, error) => null,
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        nowProvider.overrideWithValue(() => t0),
        initialSettingsProvider.overrideWithValue(const AppSettings(autoBackup: false)),
        initialSessionProvider.overrideWithValue(user),
        secretStoreProvider.overrideWithValue(secrets),
        driveAuthProvider.overrideWithValue(withAuth ?? auth),
        backupServiceProvider.overrideWith(
          (ref) => BackupService(db, () => t0, () => ref.read(settingsProvider), _NoSwap.new, iterations: 1000),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  setUp(() async {
    db = memoryDb();
    addTearDown(db.close);
    await addMed(db, qty: 40);
    fake = FakeDrive();
    auth = FakeAuth(fake);
    secrets = MemorySecretStore();
    c = make();
  });

  test('not set up: no auth → unavailable, start does nothing', () async {
    final none = ProviderContainer(overrides: [driveAuthProvider.overrideWithValue(null), secretStoreProvider.overrideWithValue(secrets)]);
    addTearDown(none.dispose);
    expect(none.read(driveSyncProvider).available, isFalse);
    expect(await none.read(driveSyncProvider.notifier).start(), isFalse);
  });

  test('no upload without a Drive backup password', () async {
    expect(await sync().start(), isFalse);
    expect(st().connected, isTrue);
    expect(st().hasPassword, isFalse);
    await expectLater(sync().backupNow(), throwsA(isA<DriveAuthException>().having((e) => e.message, 'message', contains('password'))));
    expect(fake.backups, isEmpty);
  });

  test('start() reconnects and uploads an encrypted .rxbak that restores with the saved password', () async {
    await secrets.write(DriveSync.passwordKey, 'counter-2026');
    expect(await sync().start(), isTrue);
    final up = fake.backups.single;
    expect(up['name'], backupFileName(t0));
    final bytes = Uint8List.fromList(up['bytes'] as List<int>);
    expect(readManifest(bytes).encrypted, isTrue);

    final log = (await db.backupDao.latest(kind: DriveSync.kind))!;
    expect(log.path, '${DriveSync.pathPrefix}${up['id']}');
    expect(log.encrypted, isTrue);

    final downloaded = await sync().download(up['id'] as String);
    expect(downloaded, bytes);
    final pw = await sync().savedPassword();
    final (manifest, restored) = await unpackBackup(downloaded, currentSchema: latestSchemaVersion, password: pw);
    expect(manifest.counts.products, 1);
    expect(String.fromCharCodes(restored.sublist(0, 15)), 'SQLite format 3');
    await expectLater(unpackBackup(downloaded, currentSchema: latestSchemaVersion, password: 'wrong-pass'), throwsA(isA<BackupException>()));
  });

  test('daily backup skips when already done today, switched off, or disconnected', () async {
    await secrets.write(DriveSync.passwordKey, 'counter-2026');
    await sync().start();
    expect(await sync().maybeAutoBackup(), isFalse, reason: 'already backed up today');
    final tomorrow = t0.add(const Duration(days: 1));
    await sync().setAutoBackup(false);
    expect(await sync().maybeAutoBackup(now: tomorrow), isFalse, reason: 'switched off');
    await sync().setAutoBackup(true);
    await sync().disconnect();
    expect(await sync().maybeAutoBackup(now: tomorrow), isFalse, reason: 'not connected');
    await sync().connect();
    expect(await sync().maybeAutoBackup(now: tomorrow), isTrue);
    expect(fake.backups.length, 2);
  });

  test('offline: clear message, stays connected; 401: asks to connect again', () async {
    await secrets.write(DriveSync.passwordKey, 'counter-2026');
    await sync().start();
    fake.failWith = const SocketException('no network');
    await expectLater(sync().backupNow(), throwsA(isA<DriveAuthException>()));
    expect(st().lastError, contains('No internet'));
    expect(st().connected, isTrue);
    expect(st().busy, isFalse);

    fake.failWith = 401;
    await expectLater(sync().backupNow(), throwsA(isA<DriveAuthException>()));
    expect(st().lastError, contains('Connect again'));
    expect(st().connected, isFalse);
  });

  test('keeps the newest 30 on Drive and drops their log rows', () async {
    await secrets.write(DriveSync.passwordKey, 'counter-2026');
    await sync().start();
    for (var i = 0; i < DriveSync.keep; i++) {
      await sync().backupNow();
    }
    expect(fake.backups.length, DriveSync.keep);
    expect((await db.backupDao.history(kind: DriveSync.kind)).length, DriveSync.keep);
  });

  test('password needs 6+ characters; manual actions need the backups permission', () async {
    await expectLater(sync().setPassword('short'), throwsA(isA<DriveAuthException>()));
    await sync().setPassword('counter-2026');
    expect(st().hasPassword, isTrue);

    final cashier = make(user: const SessionUser(name: 'Cashier', role: StaffRole.cashier));
    expect(() => cashier.read(driveSyncProvider.notifier).backupNow(), throwsA(isA<PermissionDenied>()));
    expect(() => cashier.read(driveSyncProvider.notifier).connect(), throwsA(isA<PermissionDenied>()));
  });
}
