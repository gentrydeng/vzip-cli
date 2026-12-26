# vzip-cli

[简体中文](README.zh-CN.md)

A standalone command-line tool for reading Steam’s **VZip (VZa)**, **VZstd (VSZa)** and **VSZd** streams. A **7-Zip Formats plugin** is available separately. **VZd is not supported.**

[v0.2.0](https://github.com/gentrydeng/vzip-cli/releases/tag/v0.2.0) added VSZd support. Only VSZd needs a matching source block for testing and extraction.

Download the [CLI or plugin](https://github.com/gentrydeng/vzip-cli/releases) for your architecture. Each includes its own Zstandard decoder. If you use both, update both packages. See the [changelog](CHANGELOG.md) for security fixes.

## Features and limits

- Identify, list, test and extract a single compressed stream.
- Decode LZMA with LZMA SDK and Zstandard with the upstream Zstandard library.
- Validate framing, output length and CRC32 with bounded streaming buffers.
- Build for Windows x86, x64 and ARM64. Match the plugin to the **7-Zip process architecture**.

Windows 10/11 are the target systems. Compatibility with other older Windows versions is not claimed. VZd, archive creation and updates are not implemented. VSZa currently has synthetic test coverage; a real Valve sample remains to be validated. VSZd has synthetic coverage and one private real-pair validation; public tests redistribute no game data. GUI and all historical 7-Zip versions are not covered by the automated checks.

VZip is a single-stream wrapper, and its payload need not be a ZIP. Extraction returns the payload bytes; it does not list files inside an inner ZIP. Listing alone does not verify integrity. CRC32 detects corruption and does not authenticate a Steam manifest or publisher. Format names follow SteamKit; “Valve ZIP” is not presented as a verified official expansion.

## Formats

The following framing notes are based on pinned SteamKit implementations and one locally verified real VSZd pair, not a complete Valve-published specification. Multi-byte integers are little-endian, and literal markers use actual byte order.

| Format/marker | Frame | Supported |
| --- | --- | --- |
| VZip/`VZa` | `VZa`; 4-byte timestamp/CRC field; 5-byte LZMA properties; raw LZMA stream; 4-byte output CRC32; 4-byte output length; `zv`. | Yes: identify, list, test and extract. |
| VZstd/`VSZa` | `VSZa`; 4-byte CRC32; Zstandard frame; 4-byte output CRC32; 4-byte output length; 4-byte unknown field; `zsv`. | Yes: identify, list, test and extract. |
| VSZd (Zstandard delta)/`VSZd` | `VSZd`; 4-byte output CRC32; Zstandard frame with a matching source block as raw prefix; 4-byte output CRC32; 4-byte output length; 4-byte unknown field; `zsv`. | Yes: identify/list without source; test/extract requires the matching source block. |
| VZip Delta/`VZd` | `VZd`; 4-byte CRC field; 5-byte LZMA properties; LZMA delta stream using the original data block as a preset dictionary; 4-byte output CRC32; 4-byte output length; `zv`. | No: not implemented; requires the original data block. |

Fixed overhead is 22 bytes for VZa/VZd and 23 bytes for VSZa/VSZd. The VZa header field is not always a timestamp. No invented meaning is assigned to the VSZa/VSZd unknown field, and header/footer CRC values are checked for consistency. VZa streams can have or omit an LZMA EOS marker. VZd framing and original-block position semantics follow [SteamKit's VZipDeltaUtil](https://github.com/SteamRE/SteamKit/blob/2049844fdf746420c9f31a9575d4b75c40a5d575/SteamKit2/SteamKit2/Util/VZipDeltaUtil.cs); this project has not validated a real VZd sample.

Output length is treated as unsigned 32-bit without allocating the whole output. Default LZMA dictionary and Zstandard window limits are 128 MiB, with 64 KiB streaming buffers. A VSZd source block must be nonempty and is separately limited to 128 MiB, retained in memory as a raw prefix during decoding; the entire output is not allocated. Excess compressed data and concatenated frames are rejected. These are implementation policies, not a claim to cover every Valve use case.

The handler exposes one payload stream without interpreting inner archive paths. It implements `IInArchive`, not `IOutArchive`. Test mode decodes and checks CRC. Input names with suffixes after `.vz` are identified by content. The outer frame has no reliable filename, so the output name is derived from the input, falling back to `payload`. Host cancellation and I/O errors are propagated.

## Use

Download and extract the CLI package matching your Windows architecture. Open PowerShell in the extracted directory. The CLI requires neither 7-Zip nor GitHub CLI.

```powershell
.\vzip.exe inspect 'example.zip.vz'
.\vzip.exe test 'example.zip.vz'
.\vzip.exe extract 'example.zip.vz' 'payload.zip'
```

VSZd `inspect` requires no source and reports `requires_base=true`. Explicitly supply the exact source block with `--base` for testing/extraction:

```powershell
.\vzip.exe inspect 'update.vszd'
.\vzip.exe test 'update.vszd' --base 'source.bin'
.\vzip.exe extract 'update.vszd' 'target.bin' --base 'source.bin'
```

The CLI does not automatically search companion files or Steam directories. `--base` is accepted only for VSZd test/extract. Missing, empty, oversized or unreadable sources fail. An incorrect source normally causes decoding/CRC failure, but the frame has no strong source identity: the caller must confirm the pairing, and CRC32 is not authentication.

The CLI refuses to overwrite an existing output and commits its temporary file only after validation. Its exit codes are `0` success, `1` processing failure and `2` invalid arguments. `inspect` reports structure without checking payload integrity. Host-managed extraction can leave partial output on failure.

## Optional 7-Zip plugin

Use a full Windows 7-Zip installation. Obtain the **Formats** package matching the 7-Zip process architecture from a successful Actions run or a published release, then extract it. CLI packages are separate. From the extracted package directory, run these commands in an elevated PowerShell session when 7-Zip is installed under Program Files.

Close 7-Zip first and set `$sevenZip` to your installation folder. For 32-bit 7-Zip on 64-bit Windows, choose the x86 plugin.

```powershell
$sevenZip = 'C:\Program Files\7-Zip'
New-Item -ItemType Directory -Path (Join-Path $sevenZip 'Formats') -Force | Out-Null
[IO.File]::Copy((Join-Path (Get-Location) 'Formats\VZip.dll'), (Join-Path $sevenZip 'Formats\VZip.dll'), $false)
& (Join-Path $sevenZip '7z.exe') i
```

`VZip`, `VZstd` and `VZstdDelta` should appear in the format list. Stop if loading fails. Copying refuses to overwrite an existing plugin; review any installed copy before replacing it. No reboot is required. To uninstall, close 7-Zip processes and remove only `Formats\VZip.dll`.

Plugin examples after installation:

```powershell
& (Join-Path $sevenZip '7z.exe') t 'example.zip.vz'
& (Join-Path $sevenZip '7z.exe') x 'example.zip.vz' '-opayload'
```

For VSZd, place the source beside the frame using its complete filename plus `.base`: for example, `update.vszd` and `update.vszd.base`. The plugin uses the standard volume callback, without accessing Steam or account configuration:

```powershell
[IO.File]::Copy('source.bin', 'update.vszd.base', $false)
& (Join-Path $sevenZip '7z.exe') l 'update.vszd'
& (Join-Path $sevenZip '7z.exe') t 'update.vszd'
& (Join-Path $sevenZip '7z.exe') x 'update.vszd' '-otarget'
```

The companion name preserves every suffix of the input filename. Listing does not read the source. Test/extract reports unavailable data when the companion is missing. Hosts need IArchiveOpenVolumeCallback; without it listing still works, but VSZd test/extract does not. GUI behavior is not comprehensively validated.

## Build and test

Install Visual Studio C++ Build Tools for the target architecture, the Windows SDK and full 7-Zip. Use CMake 3.24 or later with Visual Studio 2022, or [CMake 4.2 or later](https://cmake.org/cmake/help/latest/generator/Visual%20Studio%2018%202026.html) with Visual Studio 2026. The plugin tests target 7-Zip 26.06. The build uses the separate LZMA SDK 26.05.

Run these commands from the repository root in a non-administrator PowerShell session.

```powershell
.\scripts\Build.bat -Architecture x64 -RequireTests -SkipPackage -NoPause
.\tests\Test-Host.bat -Architecture x64 -NoPause
.\scripts\Package.bat -Architecture x64 -RequireHostTests -NoPause
```

Use `x86` or `ARM64` for other targets. With `-RequireTests`, the build must run the target tests. Cross-compiling alone does not validate execution. Stop on any failing command. Scripts prefer PowerShell 7 and support Windows PowerShell 5.1 fallback without changing system policy. `-NoPause` avoids an interactive wait. `-Silent` hides output and preserves the exit status.

CMake reads download URLs and SHA-256 digests from [dependencies.lock.json](dependencies.lock.json) to verify the LZMA SDK 26.05 and Zstandard 1.6.0 archives. For offline builds, pass independently verified source directories using `-SdkSource` and `-ZstdSource`. For local directories CMake checks only the version headers and license files. Verify the remaining files yourself.

By default, the host test downloads the matching 7-Zip 26.06 installer, checks its SHA-256 and uses a local copy of 7-Zip to extract the host into a temporary directory. It never runs the installer or changes the system installation. Pass `-InstallerPath` to reuse a cached installer. Local tests also accept `-HostDirectory` for an existing host of the required version and architecture. That option skips the installer digest check.

Builds and private validation metadata go to `.local`. Component staging directories are `dist/cli-<architecture>` and `dist/formats-<architecture>`. Final ZIPs go to `release`. These generated directories are ignored. Without `-SkipPackage`, Build also creates both component packages. Local Build or Package can use `-IncludeSource` to create `release/source.zip`; Actions and Releases do not create an extra source archive.

For each of `x64`, `x86` and `arm64`, the output filenames are `vzip-cli-<architecture>.zip` and `vzip-formats-<architecture>.zip`:

```text
CLI ZIP                       Formats ZIP
vzip.exe                      Formats/VZip.dll
README/                       README/
  README.md                     README.md
  README.zh-CN.md                README.zh-CN.md
LICENSES/                     LICENSES/
```

Package READMEs contain component usage only. LICENSES retains the project license, original dependency notices and bilingual attribution. Repository documentation, dependency locks, build metadata and checksums are not embedded in binary packages.

## Build provenance

Each release provides one `SHA256SUMS` file for the six binary ZIPs. To check the x64 CLI, download `vzip-cli-x64.zip` and `SHA256SUMS` into the same directory. Open PowerShell there and run the following commands on the original ZIP.

```powershell
Get-FileHash .\vzip-cli-x64.zip -Algorithm SHA256
Select-String -LiteralPath .\SHA256SUMS -SimpleMatch 'vzip-cli-x64.zip'
```

Compare the two SHA-256 values, ignoring letter case. If they differ, stop and download both files from the same release again.

GitHub Actions also generates build attestations for the ZIPs, CLI and DLL on `main`. To verify a ZIP's provenance, you can optionally install [GitHub CLI](https://cli.github.com/) and run the following command.

```powershell
gh attestation verify .\vzip-cli-x64.zip -R gentrydeng/vzip-cli
```

Attestations establish build provenance; they are not Authenticode signatures, a security audit or a claim of byte-identical reproducible builds.

## License, independence and AI work

Original project code is [MIT licensed](LICENSE). Third-party works retain their own rights and licenses; see [third-party notices](THIRD-PARTY-NOTICES.md).

This is an independent third-party project with no direct affiliation, official cooperation, sponsorship or endorsement from Valve, Igor Pavlov/7-Zip, M2-Team/NanaZip, SteamRE/SteamKit, Meta, Microsoft, GitHub or OpenAI. Relevant works, names and marks belong to their respective rights holders.

OpenAI Codex performed most design, coding, testing, documentation and local build/validation work at the maintainer's request. The maintainer decides scope and publication and is responsible for human review and acceptance. This disclosure does not claim completed human review, OpenAI copyright ownership, vendor auditing or endorsement. Commits submitted by Codex use a `[Codex]` title prefix and `Submitted-by: OpenAI Codex` trailer; their email can still associate them with the maintainer's GitHub account.
