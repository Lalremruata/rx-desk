# 10. Backup and restore

[← Contents](README.md)

All your data (medicines, stock, bills, customers, stockists, settings and staff) is kept in one
file on this computer. **If the computer is lost, stolen or its disk fails, the data goes with
it**, unless you have a backup somewhere else.

**Who can do this:** Owner (permission *Export or restore backups*). Others see *"Your role
can't export backups."*

The tiles at the top show **Storage** (**On this device**, or **Device + Drive** once Google Drive
is connected), **Records** (how many medicines and
invoices) and **Last backup**.

![Backup & restore](images/09-backup.png)

## Make a backup now

1. Go to **Backup & restore** (or press **Back up now** on the menu card).
2. **Encrypt with password** is on by default and recommended for patient data. Type the
   **Password** (at least 6 characters) and **Confirm password**.
3. Press **Back up now**. A progress bar runs, then *"Backup saved · rxdesk-backup-….rxbak"*.

> **Keep the password safe.** Without it, the backup can't be restored, and nobody can recover it.

The file is named like `rxdesk-backup-2026-11-16-1830.rxbak`. **Copy it off this computer**:
to a pen drive, an external disk, or another computer.

## Automatic backups

Under **Automatic backup**:

- **Back up automatically:** on by default.
- **Frequency:** **Daily**, **Weekly** or **Monthly**.
- **Folder:** `Documents/RxDesk/Backups` unless you choose another with **Change folder**.
  Choosing a folder on a USB or network drive keeps a copy away from this computer.
- **Run now** makes one immediately.

Automatic backups run **when RxDesk closes**, and when it **first opens on a day** if one is due.
The latest 30 are kept and older ones are removed.

> Automatic backups are **not** password-protected. Keep that folder private.

## Google Drive backups

A copy in Google Drive survives even if the computer is stolen or its disk dies. This is
**optional** and **off until you connect an account**. It is the only part of RxDesk that uses
the internet.

The **Google Drive** card on the Backup & restore screen shows one of three states:

- *"Google Drive is not set up in this build."* This copy of RxDesk was built without Google
  sign-in keys, so Drive backups aren't available. Everything else works as usual.
- **Connect Google Drive**: not connected yet.
- **Connected as** *your-account@gmail.com*, with a green **Connected** badge.

![Google Drive card, connected](images/09-backup-drive.png)

### Connect and set a password

1. Press **Connect Google Drive**. The button changes to *Waiting for Google…*.
   - **Windows:** Google's sign-in page opens in your web browser. Sign in, allow access, then
     come back to RxDesk.
   - **Android:** pick the Google account from the list.
2. You see *"Google Drive connected"*. A yellow note asks you to **set a Drive backup password**.
3. Press **Set password**, type the **Password** (at least 6 characters), type it again in
   **Confirm password**, and press **Save password**.

**Nothing is uploaded until a password is set.** Every backup sent to Drive is encrypted with
it, so the data stays private even in Google's cloud. RxDesk saves the password securely on this
device (Windows Credential Manager / Android Keystore), so daily backups run on their own.

> **Write the password down and keep it safe.** Restoring on another computer needs it, and
> nobody (not even Google) can recover it.

RxDesk can only see the files it creates. It can't read anything else in your Drive.

### Daily Drive backups

**Back up to Google Drive daily** is on by default. RxDesk checks when it starts and **every
hour while it is open and online**, and uploads **at most one backup a day**. Unlike the
automatic backup to a folder, it does **not** run when RxDesk closes.

Backups go into a folder called **RxDesk backups** in your Drive, with the same file name as a
manual backup (`rxdesk-backup-….rxbak`). The **newest 30** are kept and older ones are removed.
The card shows *"Last Drive backup …"*.

Press **Back up to Drive now** to upload one immediately (for example, before closing for a
holiday). You see *"Backup uploaded to Google Drive"*.

### Restore from Google Drive

1. Press **Restore from Drive…**. The list shows the backups in your Drive, newest first.
2. Tap the one you want. RxDesk downloads it.
3. The usual restore steps follow (see *Restore from a backup* below). RxDesk tries the saved
   Drive password first, so you're only asked for it on a new device or if you changed it.

**Moving to a new computer with Drive:** install RxDesk, create an Owner account to get in,
connect the **same** Google account, set the **same** Drive password, and press
**Restore from Drive…**.

### Change the password or disconnect

- **Change password**: new backups use the new password. **Backups made before the change still
  need the old password**, so keep it until those have aged out (30 days of daily backups).
- **Disconnect**: daily Drive backups stop. Backups already in Drive stay there.

### If something goes wrong

The card shows the problem in plain words, and RxDesk tries again later:

| Message | What to do |
|---|---|
| *No internet connection. Nothing was sent to Google Drive.* | Nothing to do. It uploads once the internet is back. |
| *Google Drive access has expired or was removed. Connect again.* | Press **Connect Google Drive** and sign in again. |
| *Your Google Drive is full.* | Free up space in Google Drive, or buy more storage. |
| *Set a Drive backup password first.* | Press **Set password**. |
| *That backup is no longer on Google Drive.* | It was deleted. Pick another one. |

## Restore from a backup

Restoring **replaces** everything on this device with the backup's data.

1. Make sure no bill is being saved at the counter.
2. Press **Choose backup file…** and pick the `.rxbak` file.
3. If it is encrypted, enter its password and press **Continue**.
4. Read the confirmation (which file, how many medicines and invoices, when it was made) and
   press **Restore**.

Before restoring, RxDesk saves a **Safety** backup of today's data, so a wrong restore can be
undone. It checks that the file is complete and undamaged, and that it isn't from a newer version
of RxDesk. After restoring, RxDesk reopens the data and shows *"Restored from …"*.

**Moving to a new computer:** install RxDesk there, create an Owner account to get in, then
restore your latest backup. Staff accounts and PINs come back from the backup, so afterwards
everyone signs in with their usual PIN.

## Backup history

**History** lists each backup: **File** (with a lock icon when it has a password), **Created**,
**Size** and **Type** (**Manual**, **Auto**, **Safety** or **Drive**). Each row has a **Restore** button.
