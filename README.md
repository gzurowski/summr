<p align="center">
    <img src="Summr/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" alt="Summr">
</p>

# Summr

Summr is a native macOS app for verifying and creating checksum files.
It currently supports [MD5](https://en.wikipedia.org/wiki/MD5), [SHA-1](https://en.wikipedia.org/wiki/SHA-1), [SHA-2](https://en.wikipedia.org/wiki/SHA-2) with 256/512 bits and [SFV](https://en.wikipedia.org/wiki/Simple_file_verification),
and verifies [PAR2](https://en.wikipedia.org/wiki/Parchive) recovery sets.

![Summr verifying a photo backup](docs/images/verify.png)

## Features

- Verifies every file listed in a checksum file and shows each one as a match, mismatch, missing or unreadable.
- Verifies the files of a PAR2 recovery set, shows which are damaged or missing, and tells how many recovery blocks a repair needs (no repair yet).
- Creates one checksum file for any number of files and folders.
- Works from Finder: double-click a checksum or PAR2 file, or right-click it and choose _Verify with Summr_.
- Reads the files created with `md5sum`, `sha256sum`, `shasum`, `md5`, OpenSSL and common Windows tools.
- Hashes several files in parallel (when running on SSD).
- No ads and no data collection.

## Installation

Install with [Homebrew](https://brew.sh):

```sh
brew install --cask gzurowski/tap/summr
```

Or download the zip file from the [latest release](https://github.com/gzurowski/summr/releases/latest), unzip it and move Summr to the Applications folder.

## License

Summr is licensed under the [MIT License](LICENSE).
