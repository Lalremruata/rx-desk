import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/googleapis_auth.dart' as gauth;
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/db/db_provider.dart';
import '../../settings/application/app_settings.dart';
import '../../settings/application/settings_providers.dart';
import '../../staff/application/session.dart';
import '../data/drive_api.dart';
import '../data/drive_auth.dart';
import '../data/secret_store.dart';
import 'backup_format.dart';
import 'backup_service.dart';

part 'drive_sync.g.dart';

/// This platform's Google sign-in, or null when the build has no OAuth keys.
@Riverpod(keepAlive: true)
DriveAuth? driveAuth(Ref ref) => DriveAuth.forPlatform(ref.watch(secretStoreProvider));

/// Builds the Drive API wrapper over an authorised client (tests swap it).
@Riverpod(keepAlive: true)
DriveApi Function(http.Client) driveApiFactory(Ref ref) => DriveApi.new;

class DriveState {
  const DriveState({this.available = false, this.email, this.busy = false, this.lastError, this.hasPassword = false});

  /// False when this build has no Google OAuth keys for the platform.
  final bool available;

  /// The connected Google account, or null.
  final String? email;
  final bool busy;
  final String? lastError;

  /// Whether a Drive backup password is saved on this device.
  final bool hasPassword;

  bool get connected => email != null;

  DriveState copyWith({String? Function()? email, bool? busy, String? Function()? lastError, bool? hasPassword}) => DriveState(
        available: available,
        email: email == null ? this.email : email(),
        busy: busy ?? this.busy,
        lastError: lastError == null ? this.lastError : lastError(),
        hasPassword: hasPassword ?? this.hasPassword,
      );
}

/// Google Drive backups (SPEC §5.6): connect, back up now, daily automatic
/// backup, list and restore. Every upload is an encrypted `.rxbak` made with
/// the Drive backup password kept in the OS credential store.
///
/// This is the one place RxDesk talks to the network (CLAUDE.md rule 9),
/// and only after the user connects an account.
@Riverpod(keepAlive: true)
class DriveSync extends _$DriveSync {
  static const keep = DriveApi.keepNewest;
  static const kind = 'Drive';
  static const pathPrefix = 'gdrive:';
  static const passwordKey = 'rxdesk.drive_backup_password';

  String? _folderId;
  bool _started = false;

  @override
  DriveState build() {
    return DriveState(available: ref.watch(driveAuthProvider) != null);
  }

  DriveAuth? get _auth => ref.read(driveAuthProvider);
  SecretStore get _secrets => ref.read(secretStoreProvider);

  /// Reconnects silently, then backs up if today's Drive backup is due.
  /// Returns true if a backup was uploaded. Never throws. (The app shell
  /// calls [maybeAutoBackup] again every hour while it is open.)
  Future<bool> start() async {
    final auth = _auth;
    if (auth == null || _started) return false;
    _started = true;
    String? email;
    var hasPassword = false;
    try {
      email = await auth.restore();
      hasPassword = (await _secrets.read(passwordKey))?.isNotEmpty ?? false;
    } on Object {
      email = null;
    }
    if (!ref.mounted) return false;
    state = state.copyWith(email: () => email, hasPassword: hasPassword);
    return maybeAutoBackup();
  }

  Future<T> _run<T>(Future<T> Function(DriveAuth auth) task) async {
    final auth = _auth;
    if (auth == null) throw DriveAuthException('Google Drive is not set up in this build.');
    if (state.busy) throw DriveAuthException('A Google Drive task is already running.');
    state = state.copyWith(busy: true);
    try {
      final result = await task(auth);
      if (ref.mounted) state = state.copyWith(busy: false, lastError: () => null);
      return result;
    } on Object catch (e) {
      final message = friendlyError(e);
      if (ref.mounted) {
        state = state.copyWith(
          busy: false,
          lastError: () => message,
          // Access expired or was removed: ask to connect again.
          email: isAuthFailure(e) ? () => null : null,
        );
      }
      throw DriveAuthException(message);
    }
  }

  Future<R> _withApi<R>(DriveAuth auth, Future<R> Function(DriveApi api) task) async {
    final client = await auth.client();
    try {
      return await task(ref.read(driveApiFactoryProvider)(client));
    } finally {
      client.close();
    }
  }

  Future<String> _folder(DriveApi api) async => _folderId = await api.ensureFolder(_folderId);

  Future<void> connect() {
    requirePermission(ref, Permission.backups);
    return _run((auth) async {
      final email = await auth.signIn();
      if (ref.mounted) state = state.copyWith(email: () => email);
    });
  }

  /// Revokes Drive access. Backups already in Drive stay there; the saved
  /// backup password stays too, so old backups can still be restored.
  Future<void> disconnect() async {
    requirePermission(ref, Permission.backups);
    final auth = _auth;
    if (auth == null) return;
    await auth.signOut();
    _folderId = null;
    if (ref.mounted) state = state.copyWith(email: () => null, lastError: () => null);
  }

  /// Saves the password used to encrypt Drive backups. Backups made before
  /// a change still need the old password.
  Future<void> setPassword(String password) async {
    requirePermission(ref, Permission.backups);
    if (password.length < 6) throw DriveAuthException('Use at least 6 characters.');
    await _secrets.write(passwordKey, password);
    if (ref.mounted) state = state.copyWith(hasPassword: true, lastError: () => null);
  }

  /// The saved Drive backup password, for restoring without asking.
  Future<String?> savedPassword() => _secrets.read(passwordKey);

  Future<void> setAutoBackup(bool on) async {
    final s = ref.read(settingsProvider);
    await ref.read(settingsProvider.notifier).save(s.copyWith(driveAutoBackup: on));
  }

  /// Uploads an encrypted backup, logs it, then keeps only the newest [keep].
  Future<DriveFile> backupNow() {
    requirePermission(ref, Permission.backups);
    return _backup();
  }

  Future<DriveFile> _backup() => _run((auth) async {
        if (!state.connected) throw DriveAuthException('Not connected to Google Drive.');
        final password = await _secrets.read(passwordKey);
        if (password == null || password.isEmpty) throw DriveAuthException('Set a Drive backup password first.');
        final b = await ref.read(backupServiceProvider).prepare(password: password);
        return _withApi(auth, (api) async {
          final folder = await _folder(api);
          final file = await api.upload(folder, b.bytes, b.fileName);
          final db = ref.read(appDatabaseProvider);
          await db.backupDao.log(
            fileName: file.name,
            path: '$pathPrefix${file.id}',
            sizeBytes: b.bytes.length,
            kind: kind,
            encrypted: b.manifest.encrypted,
            at: ref.read(nowProvider)(),
            sha256: b.manifest.sha256,
          );
          try {
            final removed = {for (final f in await api.prune(folder)) '$pathPrefix${f.id}'};
            for (final row in await db.backupDao.history(kind: kind)) {
              if (removed.contains(row.path)) await db.backupDao.remove(row.id);
            }
          } on Object {
            // The backup is safe; pruning can wait for next time.
          }
          return file;
        });
      });

  /// The daily Drive backup: only when connected, switched on, a password
  /// is saved, and none was made today. Never throws.
  Future<bool> maybeAutoBackup({DateTime? now}) async {
    if (!ref.mounted || !state.connected || state.busy || !state.hasPassword) return false;
    if (!ref.read(settingsProvider).driveAutoBackup) return false;
    final last = await ref.read(appDatabaseProvider).backupDao.latest(kind: kind);
    final lastAt = last == null ? null : DateTime.fromMillisecondsSinceEpoch(last.createdAt, isUtc: true).toLocal();
    if (!autoBackupDue(last: lastAt, now: now ?? ref.read(nowProvider)(), frequency: 'Daily')) return false;
    try {
      await _backup();
      return true;
    } on Object {
      return false; // lastError is shown on the Backup screen
    }
  }

  /// Backups in the "RxDesk backups" folder, newest first.
  Future<List<DriveFile>> listBackups() {
    requirePermission(ref, Permission.backups);
    return _run((auth) => _withApi(auth, (api) async => api.list(await _folder(api))));
  }

  /// Downloads a backup's bytes (the restore itself goes through the usual
  /// restore flow).
  Future<Uint8List> download(String fileId) {
    requirePermission(ref, Permission.backups);
    return _run((auth) => _withApi(auth, (api) => api.download(fileId)));
  }

  static bool isAuthFailure(Object e) =>
      (e is drive.DetailedApiRequestError && e.status == 401) ||
      e is gauth.ServerRequestFailedException ||
      e is gauth.AccessDeniedException ||
      (e is DriveAuthException && e.message.contains('Connect again'));

  /// Plain-English message for anything that can go wrong talking to Google.
  static String friendlyError(Object e) {
    if (e is DriveAuthException) return e.message;
    if (e is BackupException) return e.message;
    if (e is PermissionDenied) return e.toString();
    if (e is SocketException || e is http.ClientException || e is HandshakeException || e is TimeoutException) {
      return 'No internet connection. Nothing was sent to Google Drive.';
    }
    if (e is gauth.ServerRequestFailedException || e is gauth.AccessDeniedException) {
      return 'Google Drive access has expired or was removed. Connect again.';
    }
    if (e is drive.DetailedApiRequestError) {
      return switch (e.status) {
        401 => 'Google Drive access has expired or was removed. Connect again.',
        403 when (e.message ?? '').toLowerCase().contains('storage') => 'Your Google Drive is full.',
        403 => 'Google Drive refused the request: ${e.message ?? 'permission denied'}.',
        404 => 'That backup is no longer on Google Drive.',
        _ => 'Google Drive error ${e.status}: ${e.message ?? 'try again later'}.',
      };
    }
    return 'Google Drive backup failed: $e';
  }
}
