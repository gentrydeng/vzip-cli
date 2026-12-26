# Third-party notices

[简体中文](THIRD-PARTY-NOTICES.zh-CN.md)

Original project code is licensed under [MIT](LICENSE). That license does not replace third-party terms or grant rights to their names, marks or content.

## Incorporated dependencies

| Work | Attribution and license |
| --- | --- |
| LZMA SDK 26.05 | By Igor Pavlov. C decoder, CRC/allocation/CPU helpers and C++ interface headers come from the separate SDK distribution. Its `DOC/lzma-sdk.txt` declares public-domain status; the original notice is included in binary packages as `LZMA-SDK-NOTICE.txt`. This does not relabel the full 7-Zip source tree as public domain. [Official SDK](https://www.7-zip.org/sdk.html). |
| [Zstandard 1.6.0 source archive](https://github.com/meta/zstd/releases/download/v1.6.0/zstd-1.6.0.tar.gz) | `Copyright (c) Meta Platforms, Inc. and affiliates. All rights reserved.` Both components statically link the decoder under the [BSD-3-Clause option](https://github.com/meta/zstd/blob/v1.6.0/LICENSE). Each package includes the full license as `ZSTANDARD-LICENSE.txt`. Tests also use the encoder to generate synthetic data. |

Dependency versions, source archives and SHA-256 values are pinned in [dependencies.lock.json](dependencies.lock.json). Hash pinning does not independently authenticate a publisher signature.

The [Zstandard 1.6.0 release notes](https://github.com/meta/zstd/releases/tag/v1.6.0) describe the streaming decompression fix for [CVE-2026-124851](https://www.cve.org/CVERecord?id=CVE-2026-124851).

## References and tools

SteamRE/SteamKit contributors retain their copyrights and LGPL license. The pinned [VZipUtil](https://github.com/SteamRE/SteamKit/blob/2049844fdf746420c9f31a9575d4b75c40a5d575/SteamKit2/SteamKit2/Util/VZipUtil.cs) and [VZstdUtil](https://github.com/SteamRE/SteamKit/blob/2049844fdf746420c9f31a9575d4b75c40a5d575/SteamKit2/SteamKit2/Util/VZstdUtil.cs) informed format research. SteamKit is not bundled, and its C# implementation is not copied or translated into this project.

The full [7-Zip 26.06](https://github.com/ip7z/7zip/releases/tag/26.06) distribution serves as an external test host and extraction tool under its [original license](https://www.7-zip.org/license.txt). The plugin bundles neither the host nor a RAR implementation. Python's standard library supplied an independent LZMA test vector. MSVC, Windows SDK, PowerShell, CMake, GitHub Actions and other build tools retain their original terms and are not redistributed here.

[python-zstandard](https://github.com/indygreg/python-zstandard/tree/0.25.0), Copyright (c) 2016 Gregory Szorc, BSD-3-Clause, was used offline to generate an independent synthetic VSZd vector. It is not bundled or required by the public build.

## Rights, independence and AI work

Valve Corporation and the respective holders retain rights in Steam software/content/names/marks. Igor Pavlov/7-Zip, Meta/Zstandard, SteamRE/SteamKit, M2-Team/NanaZip, Microsoft, GitHub, CMake/Kitware, Python and OpenAI retain rights in their respective works, documentation, names and marks. Original notices within those works remain applicable. This project grants no right to distribute Valve clients or game content and bundles none of them.

This independent third-party project has no direct affiliation, official cooperation, sponsorship, authority to represent or endorsement from those parties. Compatibility, dependencies, references and use of AI services do not establish an official relationship.

OpenAI Codex performed most design, coding, testing, documentation and local build/validation work at the maintainer's request. The maintainer is responsible for requirements, scope, human review, acceptance and publication. This process disclosure does not designate OpenAI or a model as a copyright holder, claim completed human review or imply a vendor security audit, warranty or endorsement.
