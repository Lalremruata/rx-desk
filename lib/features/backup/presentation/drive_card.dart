import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/app_database.dart';
import '../../../core/db/db_provider.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/widgets.dart';
import '../../settings/application/app_settings.dart';
import '../../settings/application/settings_providers.dart';
import '../../shell/application/shell_status.dart';
import '../../staff/application/session.dart';
import '../application/backup_format.dart';
import '../application/drive_sync.dart';
import '../data/drive_api.dart';
import 'backup_screen.dart' show restoreFlow;

final _lastDriveProvider =
    StreamProvider.autoDispose<BackupEntry?>((ref) => ref.watch(appDatabaseProvider).backupDao.watchLatest(kind: DriveSync.kind));

/// Runs a Drive action and shows the outcome as a toast.
Future<void> _guard(WidgetRef ref, Future<void> Function() action, {String? done}) async {
  final toasts = ref.read(toastsProvider.notifier);
  try {
    await action();
    if (done != null) toasts.show(done);
  } on Object catch (e) {
    toasts.show(DriveSync.friendlyError(e), warn: true);
  }
}

/// Downloads a Drive backup and runs the usual restore flow, trying the
/// saved Drive password first.
Future<void> restoreFromDrive(BuildContext context, WidgetRef ref, String fileId, String fileName) async {
  final sync = ref.read(driveSyncProvider.notifier);
  try {
    final bytes = await sync.download(fileId);
    final password = await sync.savedPassword();
    if (context.mounted) await restoreFlow(context, ref, bytes, fileName, knownPassword: password);
  } on Object catch (e) {
    ref.read(toastsProvider.notifier).show(DriveSync.friendlyError(e), warn: true);
  }
}

/// Google Drive backups (SPEC §5.6): connect, password, daily switch, back
/// up now, restore, disconnect.
class DriveCard extends ConsumerWidget {
  const DriveCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final drive = ref.watch(driveSyncProvider);
    final sync = ref.read(driveSyncProvider.notifier);
    final allowed = ref.watch(canProvider(Permission.backups));

    Widget error() => drive.lastError == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: AppSpace.md),
            child: _Note(text: drive.connected ? 'Last try failed: ${drive.lastError}' : drive.lastError!, tone: StatusTone.danger),
          );

    if (!drive.available) {
      return const AppCard(
        title: 'Google Drive',
        subtitle: Text('Keep an encrypted copy of your backups in Google Drive.'),
        child: _Note(
          text: 'Google Drive is not set up in this build. See “Google Drive backups” in the README to add your Google sign-in keys.',
          tone: StatusTone.neutral,
        ),
      );
    }

    if (!drive.connected) {
      return AppCard(
        title: 'Google Drive',
        subtitle: const Text('Keep an encrypted copy of your backups in Google Drive.'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Connect a Google account and RxDesk uploads a password-protected backup to an “RxDesk backups” folder in its Drive '
              'once a day, while the app is open and online. RxDesk can only see the files it creates.',
              style: AppType.small,
            ),
            error(),
            const SizedBox(height: AppSpace.lg),
            AppButton(
              key: const ValueKey('drive-connect'),
              label: drive.busy ? 'Waiting for Google…' : 'Connect Google Drive',
              icon: Icons.add_to_drive_outlined,
              onPressed: drive.busy || !allowed ? null : () => _guard(ref, sync.connect, done: 'Google Drive connected'),
            ),
            if (!allowed) ...[const SizedBox(height: 6), Text('Your role can’t manage backups.', style: AppType.caption)],
          ],
        ),
      );
    }

    final last = ref.watch(_lastDriveProvider).value;
    final now = ref.watch(nowProvider)();
    final auto = ref.watch(settingsProvider.select((s) => s.driveAutoBackup));
    final idle = !drive.busy && allowed;
    return AppCard(
      title: 'Google Drive',
      subtitle: Text('Connected as ${drive.email}'),
      trailing: const StatusBadge('Connected', tone: StatusTone.success),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            drive.busy
                ? 'Working with Google Drive…'
                : last == null
                    ? 'No Drive backup yet.'
                    : 'Last Drive backup ${backupWhen(last.createdAt, now)}. The newest ${DriveSync.keep} are kept.',
            style: AppType.small,
          ),
          if (!drive.hasPassword) ...[
            const SizedBox(height: AppSpace.md),
            const _Note(
              text: 'Set a Drive backup password. Every backup sent to Drive is encrypted with it, so the data stays private even in Google’s cloud.',
              tone: StatusTone.warning,
            ),
          ],
          error(),
          const SizedBox(height: AppSpace.md),
          ToggleRow(
            label: 'Back up to Google Drive daily',
            help: 'Runs at startup and every hour while RxDesk is open, once per day.',
            value: auto,
            onChanged: allowed ? (v) => _guard(ref, () => sync.setAutoBackup(v), done: v ? 'Daily Drive backup turned on' : 'Daily Drive backup turned off') : null,
          ),
          const SizedBox(height: AppSpace.md),
          Wrap(
            spacing: AppSpace.gap10,
            runSpacing: AppSpace.md,
            children: [
              AppButton(
                key: const ValueKey('drive-backup-now'),
                label: drive.busy ? 'Working…' : 'Back up to Drive now',
                icon: Icons.cloud_upload_outlined,
                height: 36,
                onPressed: idle && drive.hasPassword ? () => _guard(ref, sync.backupNow, done: 'Backup uploaded to Google Drive') : null,
              ),
              AppButton.secondary(
                key: const ValueKey('drive-restore'),
                label: 'Restore from Drive…',
                icon: Icons.cloud_download_outlined,
                height: 36,
                onPressed: idle ? () => _pickAndRestore(context, ref) : null,
              ),
              AppButton.secondary(
                key: const ValueKey('drive-password'),
                label: drive.hasPassword ? 'Change password' : 'Set password',
                icon: Icons.password_rounded,
                height: 36,
                onPressed: idle ? () => _setPassword(context, ref, change: drive.hasPassword) : null,
              ),
              AppButton.secondary(
                key: const ValueKey('drive-disconnect'),
                label: 'Disconnect',
                height: 36,
                onPressed: idle
                    ? () async {
                        final ok = await showConfirmDialog(
                          context,
                          title: 'Disconnect Google Drive?',
                          message: 'Daily Drive backups stop. Backups already in Drive stay there.',
                          confirmLabel: 'Disconnect',
                        );
                        if (ok) await _guard(ref, sync.disconnect, done: 'Google Drive disconnected');
                      }
                    : null,
              ),
            ],
          ),
          if (!allowed) ...[const SizedBox(height: 6), Text('Your role can’t manage backups.', style: AppType.caption)],
        ],
      ),
    );
  }

  Future<void> _setPassword(BuildContext context, WidgetRef ref, {required bool change}) async {
    final pw = await showAppDialog<String>(context, builder: (_) => _SetPasswordDialog(change: change));
    if (pw == null) return;
    await _guard(ref, () => ref.read(driveSyncProvider.notifier).setPassword(pw), done: 'Drive backup password saved');
  }

  Future<void> _pickAndRestore(BuildContext context, WidgetRef ref) async {
    final picked = await showAppDialog<DriveFile>(context, maxWidth: 520, builder: (_) => const _DriveBackupsDialog());
    if (picked == null || !context.mounted) return;
    await restoreFromDrive(context, ref, picked.id, picked.name);
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.text, required this.tone});

  final String text;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(color: tone.colors.bg, borderRadius: const BorderRadius.all(Radius.circular(12))),
        child: Text(text, style: AppType.small.copyWith(color: tone.colors.fg)),
      );
}

class _SetPasswordDialog extends StatefulWidget {
  const _SetPasswordDialog({required this.change});

  final bool change;

  @override
  State<_SetPasswordDialog> createState() => _SetPasswordDialogState();
}

class _SetPasswordDialogState extends State<_SetPasswordDialog> {
  String _pw = '', _confirm = '';
  String? _error;

  void _submit() {
    if (_pw.length < 6) return setState(() => _error = 'Use at least 6 characters');
    if (_pw != _confirm) return setState(() => _error = 'Passwords don’t match');
    Navigator.of(context).pop(_pw);
  }

  @override
  Widget build(BuildContext context) => AppDialogPanel(
        semanticLabel: 'Drive backup password',
        children: [
          Text(widget.change ? 'Change Drive backup password' : 'Drive backup password', style: AppType.dialogTitle),
          Text(
            'Drive backups are encrypted with this password. It is saved securely on this device so daily backups run on their own. '
            'Write it down: restoring on another device needs it.'
            '${widget.change ? ' Backups made before the change still need the old password.' : ''}',
            style: AppType.small.copyWith(color: AppColors.textSecondary),
          ),
          AppTextField(
            key: const ValueKey('drive-password-field'),
            label: 'Password',
            value: _pw,
            autofocus: true,
            error: _error,
            onChanged: (v) => setState(() => _pw = v),
          ),
          AppTextField(
            key: const ValueKey('drive-password-confirm'),
            label: 'Confirm password',
            value: _confirm,
            onChanged: (v) => setState(() => _confirm = v),
            onSubmitted: (_) => _submit(),
          ),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: AppSpace.gap10,
            children: [
              AppButton.secondary(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
              AppButton(label: 'Save password', onPressed: _pw.isEmpty ? null : _submit),
            ],
          ),
        ],
      );
}

class _DriveBackupsDialog extends ConsumerStatefulWidget {
  const _DriveBackupsDialog();

  @override
  ConsumerState<_DriveBackupsDialog> createState() => _DriveBackupsDialogState();
}

class _DriveBackupsDialogState extends ConsumerState<_DriveBackupsDialog> {
  late final Future<List<DriveFile>> _files = ref.read(driveSyncProvider.notifier).listBackups();

  @override
  Widget build(BuildContext context) => AppDialogPanel(
        semanticLabel: 'Restore from Google Drive',
        children: [
          Text('Restore from Google Drive', style: AppType.dialogTitle),
          SizedBox(
            height: 320,
            child: FutureBuilder<List<DriveFile>>(
              future: _files,
              builder: (context, snap) {
                if (snap.hasError) return Center(child: Text(DriveSync.friendlyError(snap.error!), textAlign: TextAlign.center, style: AppType.small));
                final files = snap.data;
                if (files == null) return const Center(child: CircularProgressIndicator());
                if (files.isEmpty) return const EmptyState(title: 'No backups in Google Drive yet', message: 'Back up to Drive first.');
                return ListView.builder(
                  itemCount: files.length,
                  itemBuilder: (context, i) {
                    final f = files[i];
                    return ListTile(
                      minTileHeight: 52,
                      leading: const Icon(Icons.lock_outline_rounded, size: 18, color: AppColors.textMuted),
                      title: Text(f.name, style: AppType.mono, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${formatBytes(f.size)}${i == 0 ? ' · newest' : ''}', style: AppType.caption),
                      onTap: () => Navigator.of(context).pop(f),
                    );
                  },
                );
              },
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: AppButton.secondary(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
          ),
        ],
      );
}
