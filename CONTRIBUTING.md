# Contributing to AI Storage Map

Thank you for helping improve **AI Storage Map**. Because this tool inspects developer workstations and handles cache directories adjacent to active AI transcripts, credentials, and local models, every contribution must uphold strict safety and verification standards.

## Safety Bar for New Discovery or Cleanup Rules

1. **Read-Only First**:
   - New AI applications, CLIs, or model runtimes should start as **read-only discovery** rules (`Keep` or `Needs Verification`).
   - Never read conversation bodies when file metadata or header fields suffice, and never follow symlinks or Windows reparse points outside approved roots.
2. **Evidence Required for Any Cleanup Rule**:
   - **Publisher Identity**: Verify official bundle identifiers and code-signing Team IDs (or Windows Authenticode publisher certificates), plus the embedded Electron/Chromium framework version.
   - **Offline Regeneration Proof**: Using an isolated, network-blocked profile of the matching upstream runtime, verify that removing *only* the target cache directory allows clean regeneration with identical rendering/execution output while leaving adjacent state untouched.
   - **Structural Validation**: Validate cache magic bytes, clean index shutdown flags, and exact block/chunk references during preview and again immediately before staging.
   - **Running-Process & Lock Protection**: Pause and exclude the target from previewable estimates whenever the owning app is running or files are locked.
3. **Honest Space Accounting**:
   - UI copy, CLI output, and documentation must strictly separate **previewable reclaim estimates** from **actually freed disk space**.
   - Staging files into the same-volume Recovery vault does **not** free disk space and must never be labeled as freed space.
4. **Zero Personal Data in Fixtures or Docs**:
   - Never commit real personal paths (`/Users/<real-name>/...`), real session files, API keys, hostnames, emails, or personal machine inventory snapshots. Use synthetic temporary fixtures only.

## Required Local Checks Before Submitting a PR

### macOS

```bash
# 1. All unit tests must pass with 0 failures and 0 warnings
swift test

# 2. All 9 localization files must have identical keys and valid format specifiers
python3 scripts/check-localizations.py

# 3. Build app bundle and verify packaged localizations
bash scripts/build-app.sh
python3 scripts/check-localizations.py "dist/AI Storage Map.app"

# 4. If touching packaging or signing scripts, run the notarization fixture suite
bash scripts/test-package-notarized-macos.sh
```

### Windows (when modifying `windows/`)

```powershell
powershell.exe -NoProfile -File .\windows\Start-StorageMap.ps1 -VerifyOnly
powershell.exe -NoProfile -File .\windows\Test-StorageInventory.ps1
powershell.exe -NoProfile -File .\windows\Test-WindowsCleanupTransfer.ps1
powershell.exe -NoProfile -File .\windows\Test-WindowsCleanupPractice.ps1
powershell.exe -NoProfile -File .\windows\Test-WindowsLiveCleanup.ps1
```
