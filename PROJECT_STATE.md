# Arc Reader · Project state

- Public Stable release: [2.2.18](https://github.com/C666249/ArcReader/releases/tag/v2.2.18), Android versionCode 29, package `com.c666249.arc_reader`.
- Release source commit: `b851ed743785786c089f4fcba23e19dc87d97ffd`. The default `stable` branch adds documentation; `dev` is for future development. `main` preserves migration/release orchestration and verification history.
- Original migration baseline: [2.2.17 source snapshot](https://github.com/C666249/ArcReader/tree/5072ad3f92b0dfc9e0619ab6fcb5e04d39a54323), no build-time hydration needed.
- Fixed Android certificate SHA-256: `3834120173adc847641bff5c596009c6d0c1959cd9a2f28151c0b82c904099bb`. Never change package or signer for normal upgrades, and do not commit signing materials. The older signer cannot upgrade in place.
- The [public release workflow](https://github.com/C666249/ArcReader/actions/runs/50575504668) independently checked APK identity/signature and fetched public update metadata and APK without credentials, verifying the SHA-256. Future releases need a strictly greater versionCode, accepted asset name, exact release versionCode metadata, SHA-256, and the same certificate.
- Android [native update emulator QA](https://github.com/C666249/ArcReader/actions/runs/50567633379) downloaded over a local HTTPS fixture, inspected the signed APK, installed 29 to fixture 30 in the system installer, preserved a synthetic app data marker, and reopened. This used API 35 x86_64 with a test entry point, not the production ARM64 settings screen or the owner's phone.
- [Cross-version backup contract](https://github.com/C666249/ArcReader/actions/runs/50572982252) verified old export and new import/reload of a synthetic shelf, position and bookmark. Local originals, offline text and account information are not covered by that test.
- Consumer APK uses four parallel verified ranges when supported, and falls back to a single stream. Persistent download pause/resume is not implemented.
- Site publish source: `stable:/docs`. Apps use GitHub Releases directly; Pages availability is not required for update checks.
- Repository owner confirmed the preset catalog was personally compiled and authorized publication. Preserve upstream and third-party notices; do not infer that source rules confer rights to third-party books.
