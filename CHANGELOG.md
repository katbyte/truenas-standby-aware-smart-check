# Changelog

## Unreleased

- **Signed images**, each with a record of how it was built. `gh attestation verify` checks one.
- **A release needs a signed tag.** One made without `git tag -s` stops before anything is built.

## 0.1.0 (2026-12-15)

- **First version.** TrueNAS's 90-minute SMART check skips a disk that is asleep, on 25.10 and 27.
