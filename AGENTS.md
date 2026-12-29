# Notes for coding agents

Silent Wallet: an offline Android expense manager in Flutter. The layout of the code is in [README.md](README.md).

## Check your work

```bash
dart format lib test
flutter analyze
flutter test
```

## Rules that are easy to break

- **No network.** Do not add the `INTERNET` permission or any package that needs it.
- **Money is an `int` in paise.** Format with `money()` and parse with `parseAmount()` / `parseBalance()` from `lib/util.dart`.
- **Colours come from the theme** (`Theme.of(context).colorScheme`, `AppColors.of(context)`), never from `Settings` or hard-coded brand values. There are five colour themes, each light and dark; `test/theme_test.dart` checks their contrast.
- **Backups must keep restoring.** New database columns need a default for older data and older backup files; a new table needs a step in `Repo.upgradeSchema` and must be optional in `restoreAll`.
- **The Add screen has size tests** (`test/tx_edit_layout_test.dart`): 20 categories stay visible on a 411×911 phone with the keyboard open.
- Widget tests use `FakeRepo` in `test/test_support.dart`. `test/repo_db_test.dart` tests balances and restore on plain SQLite (`Repo.withDb`, `Repo.createSchema`); SQLCipher has no automated tests; recurring catch-up is only tested for add-on-the-1st rules.
- Search waits 250 ms after typing: widget tests must `pump(const Duration(milliseconds: 300))` after `enterText` before checking results.

## Releasing

- Set the version in **both** `pubspec.yaml` (`version:`, and always raise the number after `+`) and `lib/screens/more_screen.dart`.
- Build with `flutter build apk --release --split-per-abi`. Signing needs `android/key.properties`, which is not in git.
- Install over the existing app (`adb install -r`). Never uninstall first: that deletes the user's data.
