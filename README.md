# Silent Wallet

An offline expense manager for Android. **Everything stays on the phone** — no account, no cloud, no analytics, and no internet permission.

## Download

**[Get the latest APK from Releases](https://github.com/navs7/SilentWallet/releases/latest)** — pick `arm64-v8a` unless your phone is very old. Checksums are in `SHA256SUMS.txt` on the same page; install steps are in [INSTALL-GUIDE.md](INSTALL-GUIDE.md).

## Features

- Expenses, income and transfers between accounts (Cash, Bank, Card, UPI / Wallet, …)
- Built-in categories plus your own (custom name, icon and colour)
- A month card on Transactions showing what is left of your income
- Monthly budgets on a Budgets tab: overall, per category or per word in the note, with what is left, safe spend per day, the expenses behind each budget, a limit slider marked with the saved amount and the recent average, a label on the Add screen that fills as the budget is used, and a notification at 80% and 100%
- Budget history: each ended month with its limits and what was spent (months before this feature are marked as estimates; **Count this month** confirms their limits so their leftover reaches e-Gullak)
- e-Gullak: a piggy bank with several goals, filled from what is left of the budgets you pick; link a budget to a goal and move its leftover in one tap at month end. The unsaved leftover is listed by budget, and **Add money** is filled in from the linked one. It is a record only: account balances do not change
- Add screen with the categories as an icon grid that stays on screen while you type the note
- Five colour themes (Green, Indigo, Charcoal, Terracotta, Plum), each with a light and dark look; changing theme or colour sends a colour wash across the screen
- Bottom tabs with a pill that glides to the selected tab; tapping a tab scrolls it back to the top
- A More tab with the last backup date up top, then Security, Reminders and Appearance settings
- Amount keypad with a built-in calculator (+ − × ÷); transactions saved without a category go under "Other"
- Note suggestions from your earlier notes
- A default account that new transactions start on
- Search across notes, categories, accounts and amounts (the box grows out of the search button), with filters for time period, account, amount range and any number of categories (tick them, or Select all)
- Recurring rules (daily / weekly / monthly / yearly) that post automatically when due; a monthly expense can instead be added on the 1st of its month, keeping its own date (it appears the first time the app is opened on or after the 1st, and counts in balances and budgets from then)
- Bulk update of recurring rules: make active, pause, add on the 1st or on the due date, delete
- Motion: Save turns into a spinner and tick, amounts roll, rows cascade in and fold away when deleted (all off when the phone asks for reduced motion); swipe a transaction, account, budget or recurring rule left to delete it
- A repeat button on the Add page: save an entry and have it repeat daily / weekly / monthly / yearly
- A daily reminder at 8:00 pm (on by default, changeable) that is skipped on days you have already added an entry
- Reports for any month, year, custom date range or all time: total, a bar for each category (tap one to see the entries behind it), income and savings, monthly trend
- Receipt photos attached to transactions
- A comment box on every entry (longer text, separate from the short note), searchable and included in the CSV export
- A copy button on the edit page that starts a new entry pre-filled from an existing one
- App lock with fingerprint / face / phone PIN
- Password-encrypted backup and restore, with a local reminder every week, 2 weeks or month
- CSV export for spreadsheets
- Currency: INR (₹)

## Privacy and security design

| Goal | How it is done |
|---|---|
| Nothing leaves the device | The release build has no `INTERNET` permission (removed in `android/app/src/release/AndroidManifest.xml`), so Android blocks all network access. No analytics, crash reporting or cloud SDKs. The one link in the app (the developer's other apps, at the bottom of **More**) opens in your browser and carries no data. |
| Encrypted data at rest | SQLite database encrypted with SQLCipher (AES-256). The key is random, created on first launch and stored in the Android Keystore via `flutter_secure_storage` — it is never shown or sent anywhere. |
| Encrypted receipts | Each photo is stored as an AES-256-GCM encrypted file in the app's private folder; the picked cache copy is deleted. |
| App lock | `local_auth` (biometric or device credential). The app re-locks when sent to the background. |
| Screen privacy | `FLAG_SECURE` blocks screenshots and screen recording and hides the recent-apps preview. It is on by default; **More → Allow screenshots** turns it off when you need a screenshot. |
| No silent cloud copies | `allowBackup="false"` and data-extraction rules exclude all app data from Google backup and device transfer. |
| Backups you control | **More → Backup & restore** produces a `.swbak` file: a zip of the data and receipts, encrypted with AES-256-GCM using a key derived from your password (PBKDF2-HMAC-SHA256, 600,000 iterations, random salt; files made by older versions with 120,000 still restore). The password cannot be recovered. |

**Limits:** losing the phone without a backup file means losing the data. Uninstalling or clearing app data deletes the encryption key with it. The app lock protects the UI; the encryption protects the files at rest.

## Using the app

See [INSTALL-GUIDE.md](INSTALL-GUIDE.md) for sideloading steps, first-run setup and how to back up and restore.

## Building

Requirements: JDK 17, Android SDK (platform 35/36, build-tools 35), Flutter (stable).

```bash
flutter pub get
flutter analyze
flutter test
flutter run                                 # debug build on a connected phone
flutter build apk --release --split-per-abi # per-CPU release APKs
```

### Release signing

Release builds are signed with a key that is **not** in this repository. Create `android/key.properties` (git-ignored) pointing at your keystore:

```properties
storePassword=<your store password>
keyPassword=<your key password>
keyAlias=<your key alias>
storeFile=<path to your .jks file>
```

Keep the keystore and its password backed up. Sideloaded updates only install over an existing copy if they are signed with the **same** key.

Bump `version:` in `pubspec.yaml` for every release (for example `1.0.1+2`); Android will not install a build with the same or lower version code.

## Project layout

```
lib/
  main.dart              app start-up, lock gate
  theme.dart             colour themes and type scale
  util.dart              money formatting / parsing, dialogs
  core/
    crypto.dart          Keystore keys, AES-GCM helpers, backup container
    models.dart          Account, Category, Tx, Recurring, Budget, BudgetMonth, Goal, date rules
    budget.dart          budget sums, alert levels, suggested limit, e-Gullak pot
    repo.dart            encrypted SQLite data layer, receipts, recurring engine
  services/              settings, app lock, local notifications, budget alerts, backup/CSV
  screens/               transactions, reports, budgets, accounts, categories,
                         recurring, backup, more, onboarding, lock;
                         widgets.dart holds the shared cards and icon tiles
test/                    unit and widget tests
```

## Fonts

The app uses [Inter](https://github.com/rsms/inter), bundled in `assets/fonts` (SIL Open Font License; the licence text is in `assets/fonts/Inter-OFL.txt`), so it looks the same everywhere and needs no internet. `lib/theme.dart` holds the type scale. `flutter test tool/preview/font_preview_test.dart` renders pictures of the screens into `build/preview/`.

## Tests

`flutter test` runs unit tests for money parsing/formatting, recurring-date rules (month-end and leap years), model serialisation, and the encryption and backup format (wrong password, tampering, truncated files), plus widget tests for the screens (layout on several phone sizes, search, editing) against a fake data layer. `test/budget_test.dart` covers budget sums and alerts, `test/gullak_test.dart` the leftover sums and the e-Gullak screens. `test/repo_db_test.dart` runs the real SQL (balances, the database upgrade, old-format and failed restores, a backup round trip) on plain SQLite through `sqflite_common_ffi`. Recurring catch-up (apart from the add-on-the-1st rule), SQLCipher and biometrics are checked manually on a device.

## Tech stack

Flutter · `sqflite_sqlcipher` · `flutter_secure_storage` · `local_auth` · `cryptography` · `archive` · `fl_chart` · `image_picker` · `file_picker` · `share_plus` · `flutter_local_notifications` · `provider`
