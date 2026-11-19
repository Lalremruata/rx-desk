# RxDesk

Offline-first pharmacy management for India — billing (POS), batch-wise inventory,
GST invoices, sales register, dashboard, backup/restore, staff PINs. Flutter; Windows
desktop first, Android tablet second. No network calls.

- **`docs/user-guide/`** — the user guide for store staff (start at `docs/user-guide/README.md`)
- `CLAUDE.md` — working rules · `docs/SPEC.md` — product spec (source of truth)
- `docs/BUILD_PLAN.md` — phases · `design/` — prototype source + tokens

## Status

All BUILD_PLAN phases (0–17, incl. Purchases / order book, stockist dues, sales returns / credit notes, loose selling, customer credit / udhaar, the stockist directory, the monthly consumption register and editable inventory) are implemented with tests. Still to verify on real
hardware: Windows build + printer driver, Android tablet, barcode scanner, and the
manual release checklist at the end of `docs/BUILD_PLAN.md`.

## Develop

Requires Flutter ≥ 3.47 (Dart ≥ 3.13).

```bash
flutter pub get
dart run build_runner build          # generated *.g.dart / *.freezed.dart (not committed)
flutter analyze
flutter test                         # unit + DAO + widget + perf (perf is tagged)
flutter test --exclude-tags perf     # faster
flutter run -d windows               # or -d macos for local dev; -d <android-id>
flutter run -d windows --dart-define=SEED=true          # demo data (~1,600 items, 11 months)
flutter run -d windows --dart-define=PERF_SEED=100k     # ~100k invoice lines
```

First launch asks for the Owner's name and a 4-digit PIN. Debug builds show a
**Widget gallery** (last sidebar item).

## Release builds

```bash
flutter build windows --release      # on Windows → build/windows/x64/runner/Release/
flutter build apk --release          # Android (sign with your own key, see android/app/build.gradle.kts)
flutter build appbundle --release
```

For a Windows installer, package `build/windows/x64/runner/Release/` with MSIX
(`dart run msix:create` after adding the `msix` package) or Inno Setup. App icons are
generated from `assets/icon/` with `dart run flutter_launcher_icons`.

## Data

- One SQLite file in the app-support folder (`rxdesk.sqlite`). Schema migrations live in
  `lib/core/db/migrations.dart` (current: v8) with tests in `test/dao/backup_restore_test.dart`.
- Backups: `.rxbak` = zip of `manifest.json` + the database (AES-256-GCM with a
  PBKDF2 key when a password is set). Automatic backups go to `Documents/RxDesk/Backups`
  (latest 30 kept) and are **not** password-protected.

## Google Drive backups

Backup › **Google Drive** connects a Google account. RxDesk then uploads an **encrypted**
`.rxbak` to a **RxDesk backups** folder in that Drive once a day (while the app is open and
online), and whenever you press **Back up to Drive now**. It keeps the newest 30.
**Restore from Drive…** lists them and restores the one you pick.

- RxDesk asks only for the `drive.file` permission, so it can see only the files it creates.
- Drive backups are always encrypted with a **Drive backup password**. It is saved in the
  Windows Credential Manager / Android Keystore so daily backups run on their own. Write it
  down: restoring on another device needs it.
- On Windows, sign-in opens Google in the browser. On Android it uses the account picker.
- This is the only feature that uses the network, and only after you connect an account.

### One-time setup (your own Google sign-in keys)

Without keys the Drive card says "not set up in this build" and everything else works as before.

1. In [Google Cloud Console](https://console.cloud.google.com/), create a project, then go to
   **APIs & Services → Library** and enable the **Google Drive API**.
2. **OAuth consent screen**: choose **External**, fill in the app name and your email, and add
   the scope `.../auth/drive.file`. Add the Google accounts you'll use as **test users**.
3. **Credentials → Create credentials → OAuth client ID**, and create:
   - **Desktop app** (Windows). Note its client ID and client secret.
   - **Android**: package name `in.rxdesk.rxdesk` and the SHA-1 of your signing key
     (`cd android && ./gradlew signingReport`). Make one for each key you sign with (debug, release).
   - **Web application** (no redirect URIs needed). Android sign-in needs its client ID.
4. Copy `google_oauth.example.json` to `google_oauth.json` and fill in the three values.
5. Run or build with the keys:

   ```bash
   flutter run -d windows --dart-define-from-file=google_oauth.json
   flutter build apk --release --dart-define-from-file=google_oauth.json
   ```

   `installer/build_installer.ps1` adds the keys automatically when `google_oauth.json` exists.

`google_oauth.json` is in `.gitignore`. The desktop client secret is built into the app; Google
treats desktop secrets as not confidential.

**Weekly reconnects in Testing mode.** While the consent screen's publishing status is
**Testing**, Google expires the sign-in after 7 days. Click **Publish app** on the consent screen
to stop this. `drive.file` is a non-sensitive scope, so publishing doesn't need Google's review.

## Layout

```
lib/
  core/      db (Drift tables, DAOs, FTS, seed), money, fy, sales rules, theme, router, widgets, utils
  features/  shell, dashboard, billing, inventory, invoices, sales_register, backup, settings, staff
             each: data/ (repositories) · application/ (providers, pure services) · presentation/
test/        unit · dao · widget · perf (tag: perf) · helpers
```

Fonts (Inter, Space Grotesk) are bundled in `assets/fonts` under the SIL OFL.
