# Arc Reader 2.2.17 migration candidate

Immutable inputs: C666249/FMV f82081e64c48cc36178892cf950f2c0b2d01acfd; mikufoxxx/Wenku8_Flutter 24a31d15093fbdab2131872fcfbd97d1801da98d; yingxue6688/Wenku8_Flutter_Next 50deba87938a188e5616c81e81be6a1db1b27d21; Myfel1ne/Wenku8_Flutter 1f54fa09f6aba16f810d47e77caa76235d519e0d.

The original assembly steps produced the source before any package install or build. The per-file SHA-256 reference is in legacy/REFERENCE_SHA256SUMS. Upstream workflows are preserved verbatim in legacy/upstream-workflows but are not active. The unchanged resulting Flutter tree keeps the original bundle, code, platform plugins, tests, build configurations, and notices. Normal builds must not hydrate this tree.

Candidate only: build and runtime status are recorded in Actions, not inferred from the snapshot. Do not publish an APK or proceed to the new app version until the migration gate passes. Public distribution is pending verification of license terms and the book source catalog. Never commit signing materials or release transfer links.
