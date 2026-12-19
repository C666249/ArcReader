# Arc Reader source provenance and distribution checks

## Frozen migration inputs

| Source | Commit |
| --- | --- |
| [FMV Arc Reader integration](https://github.com/C666249/FMV/tree/f82081e64c48cc36178892cf950f2c0b2d01acfd/arc-reader-native) | `f82081e64c48cc36178892cf950f2c0b2d01acfd` |
| [Wenku8_Flutter](https://github.com/mikufoxxx/Wenku8_Flutter/tree/24a31d15093fbdab2131872fcfbd97d1801da98d) | `24a31d15093fbdab2131872fcfbd97d1801da98d` |
| [Wenku8_Flutter_Next](https://github.com/yingxue6688/Wenku8_Flutter_Next/tree/50deba87938a188e5616c81e81be6a1db1b27d21) | `50deba87938a188e5616c81e81be6a1db1b27d21` |
| [Wenku8_Flutter (Myfel1ne)](https://github.com/Myfel1ne/Wenku8_Flutter/tree/1f54fa09f6aba16f810d47e77caa76235d519e0d) | `1f54fa09f6aba16f810d47e77caa76235d519e0d` |

The independent source snapshot is `5072ad3f92b0dfc9e0619ab6fcb5e04d39a54323`. Its 1,080 reference source and resource files matched the separately generated reference hashes. Keep the migration tree immutable; the historical hydrate and patch steps are not required for normal Flutter builds. See [migration report](MIGRATION_REPORT.md) and [reference hashes](../legacy/REFERENCE_SHA256SUMS).

## Distribution gates

- Preserve [LICENSE](../LICENSE), [NOTICE](../NOTICE), and the individual terms and attribution described in [THIRD_PARTY.md](THIRD_PARTY.md). The root GPL v2 text and NOTICE's references to the GPL v3 file are distinct evidence; do not infer which grants cover all inherited code without tracing the applicable terms for the imported components.
- The preset catalog contains 12 source files and 2,640 entries, disabled by default. Disabled is not the same as absent: the definitions are in the source and bundle. The project code license does not itself establish redistribution permission for each catalog collection, artwork, or external content.
- Until those conditions are resolved, the checkout, CI artifacts and testing stay private. Do not substitute an upstream mirror or ship a GitHub token. A private Release by itself cannot provide an anonymous in-app update channel.
- Keep source and binary commitments aligned if distribution is cleared. Audit the exact artifact and its bundled files; evidence about another branch or version is insufficient.

## Verified scope

- [2.2.17 standalone build](https://github.com/C666249/ArcReader/actions/runs/50504547542): verified independently from the committed Flutter tree. Historical Dart AOT binary equivalence is unresolved; a matching tree is not a claim of APK byte identity.
- [2.2.18 ARM64 signed candidate](https://github.com/C666249/ArcReader/actions/runs/50544770198): package/version checks, pinned signer, and 17 tests passed; four skipped. Includes a real local HTTPS test of the downloader, redirect allowlist, progress and digest mismatch rejection.
- [Android emulator](https://github.com/C666249/ArcReader/actions/runs/50532884564): new signer test build 29 to fixture 30 installed over the same package, preserving the test marker and reopening ReaderActivity. Does not establish preservation of real reading records or the complete in-app download/install flow.
- Legacy 2.2.17 signer differs and is not supported for in-place upgrade into 2.2.18. Back up and check data before changing installations.
