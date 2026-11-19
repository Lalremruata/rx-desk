import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/features/backup/data/drive_api.dart';

import '../helpers/fake_drive.dart';

void main() {
  test('finds or creates the backup folder', () async {
    final fake = FakeDrive();
    final api = DriveApi(fake.client());
    final id = await api.ensureFolder();
    expect(fake.files.single['name'], 'RxDesk backups');
    expect(fake.files.single['mimeType'], DriveApi.folderMime);
    expect(await api.ensureFolder(), id, reason: 'reuses the existing folder');
    expect(await api.ensureFolder(id), id, reason: 'checks the cached ID');
    expect(await api.ensureFolder('gone'), id, reason: 'a stale cached ID falls back to search');
    expect(fake.files.length, 1);
  });

  test('uploads into the folder and downloads the same bytes', () async {
    final fake = FakeDrive();
    final api = DriveApi(fake.client());
    final folder = await api.ensureFolder();
    final bytes = Uint8List.fromList(List.generate(700, (i) => i % 256));
    final file = await api.upload(folder, bytes, 'rxdesk-backup-2026-11-09-1030.rxbak');
    expect(fake.requests.last.url.queryParameters['uploadType'], 'multipart');
    expect(file.name, 'rxdesk-backup-2026-11-09-1030.rxbak');
    expect(fake.files.last['parents'], [folder]);
    expect(fake.files.last['mimeType'], DriveApi.fileMime);
    expect(await api.download(file.id), bytes);
  });

  test('lists newest first across pages and prunes to the newest N', () async {
    final fake = FakeDrive();
    final api = DriveApi(fake.client());
    final folder = await api.ensureFolder();
    for (var i = 0; i < 5; i++) {
      await api.upload(folder, Uint8List(10), 'b$i.rxbak');
    }
    expect((await api.list(folder)).map((f) => f.name), ['b4.rxbak', 'b3.rxbak', 'b2.rxbak', 'b1.rxbak', 'b0.rxbak']);
    final removed = await api.prune(folder, keep: 3);
    expect(removed.map((f) => f.name), ['b1.rxbak', 'b0.rxbak']);
    expect((await api.list(folder)).map((f) => f.name), ['b4.rxbak', 'b3.rxbak', 'b2.rxbak']);
  });

  test('reads the account email', () async {
    expect(await DriveApi(FakeDrive().client()).accountEmail(), 'counter@example.com');
  });
}
