# Summr

Summr is a native macOS app for verifying and creating checksum files.
It currently supports MD5, SHA-1, SHA-256, SHA-512 and SFV.

## Features

- Verifies every file listed in a checksum file and shows each one as a match, mismatch, missing or unreadable.
- Creates one checksum file for any number of files and folders.
- Works from Finder: double-click a checksum file, or right-click it and choose _Verify with Summr_.
- Reads the files created with `md5sum`, `sha256sum`, `shasum`, `md5`, OpenSSL and common Windows tools.
- Hashes several files in parallel (when running on SSD).
- No ads and no data collection.
