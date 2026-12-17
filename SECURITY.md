# Security Policy

## Security & Data-Safety Model

**AI Storage Map** is designed around defensive local filesystem handling:

- **Zero Network Telemetry**: The application makes no outbound internet requests. The only optional loopback queries (`127.0.0.1`) occur when the user explicitly inspects local Ollama (`11434`) or LM Studio (`1234`) model services.
- **No Symlink or Reparse-Point Traversal**: Directory scanners, report writers, recovery vaults, and external archive transfers use `O_NOFOLLOW` / `lstat` on macOS and directory-handle relative opens (`FILE_OPEN_REPARSE_POINT` / reparse-tag rejection) on Windows.
- **Identity-Verified Mutations**: Any staging, restoration, report trashing, or external transfer re-verifies `(device, inode)` (or Win32 volume + file index), byte size, and content digest before acting, and uses non-overwriting atomic moves (`RENAME_EXCL` / `ReplaceIfExists = false`).
- **Path-Free Local Summaries & Reports**: Daily trend summaries and exported reports omit raw filesystem paths; Anonymized reports additionally omit application names and version strings.

## Reporting a Vulnerability

If you discover a security or data-safety issue (such as a symlink/TOCTOU bypass, over-broad cache matching, or unintended file mutation):

1. Please **do not** post exploit scripts targeting real user data in public issues.
2. Open a GitHub Security Advisory (or a minimal public issue describing the affected component and reproduction using synthetic fixtures only) with steps to reproduce in an isolated temporary directory.
3. Include the affected OS version, target AI client version (if applicable), and `AI Storage Map` version/commit.
