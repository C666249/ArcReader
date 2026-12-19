# Arc Reader Native 2.2.17

This release starts from the [official Wenku8 Flutter v0.5.6 tag](https://github.com/mikufoxxx/Wenku8_Flutter/releases/tag/v0.5.6), commit `24a31d1`. The public tag is a partial source snapshot. The build restores missing Dart modules and Android import, LAN, and speech plugins from [Wenku8 Flutter Next](https://github.com/yingxue6688/Wenku8_Flutter_Next/tree/50deba87938a188e5616c81e81be6a1db1b27d21) and missing preview and report art from the [Myfel1ne archive](https://github.com/Myfel1ne/Wenku8_Flutter/tree/1f54fa09f6aba16f810d47e77caa76235d519e0d). Both are pinned in the workflow. The official snapshot supplies the shelf, search and book-opening animation code.

The original search UI queries the local shelf and the enabled online sources. Built-in Shuhai, D8 and Sudu rules search their public catalogs and read the chapters in the original reader, following directory and chapter pagination. Online favorites and local books share one shelf. The Download and Import tab opens the download center, which aggregates and reports chapter and task progress. Results are labelled by source and actions. Idejian entries open on the provider's platform. The application package includes selectors and links. The source manager lets users disable the built-in adapter or add compatible Legado rules.

Android release package `com.c666249.arc_reader`, version code `28`. The distribution workflow enforces the same SHA-256 certificate as version 2.1.0. Unconfigured Actions runners produce an explicitly unsigned staging artifact for signing with the existing release key.

## 2.2.1 minimal UI change

- The bottom tab label is shortened from `下载导入` to `下载` without changing its destination, icon, interactions, or the download/import page masthead.
- Signed builds retain package `com.c666249.arc_reader` and the pinned SHA-256 signing certificate.

## 2.2.2 bulk book source package

- Presets 2,640 source definitions from the user-supplied Legado JSON, split into twelve sanitized part files (without HTTP headers, login URLs or cookies).
- Packaged sources remain disabled by default unless a user explicitly enables compatible ones; JavaScript/WebView/other unsupported expressions are never executed.
- JSON imports now accept up to 24 MB with a 4,096-entry limit for additional rules.
- Uses lazy, searchable source-manager list to avoid rendering thousands of widgets at once.
- Bundled sources are loaded from Flutter assets rather than copied to device preferences, preserving upgrades and existing user data.

## 2.2.3 compatibility and performance
- Default compatible-only source filter, plus enabled/all chips.
- Adds safe rule fallbacks, concatenation and regex substitution, not JS, WebView or signed dynamic APIs.
- Reuses network connections, limits search wait and caches recent small responses to reduce repeated chapter fetches.

- Animated shared book, detail and chapter loading skeletons with a low-contrast shimmer (honours reduced-motion).
- Each active online book download reports received bytes and sampled transfer speed, alongside chapter progress.

## 2.2.17 · Inertial liquid surface and damped harmonic settling

- Strengthens the **liquid** movement even when brightness changes slowly. A separate underdamped surface oscillator accumulates tiny gesture increments; 0.7% total brightness travel excites an independently bounded, visibly larger ripple (up to ±7.5 logical px), rather than making the animation depend entirely on a fast finger movement.
- The mean liquid fill uses a softer second-order spring (k=165, damping=10) with overshoot, while the visual free surface uses k=205, damping=8. The surface first lags or overtakes the new height, crosses equilibrium, reverses and loses energy until settled. Consecutive gestures add momentum with a 70ms minimum kick interval and bounded velocity, preventing unbounded jitter.
- Keeps the **single translucent glass shell**, pure black liquid, fixed right-center 8×98dp position, existing 0/100% limit stretch and haptics, **90ms entrance fade**, **1.5s release hold**, and **260ms disappearance**. No changes to actual display brightness calculations, reading, downloads, or package/signing identity.
- Honors reduced-motion mode (static fill with no wobble). Stops the frame ticker once both height and surface oscillators settle. Adds deterministic regressions for tiny slow steps, overshoot/rebound direction, maximum amplitude and eventual rest.

## 2.2.16 · Immediate brightness feedback with longer release hold

- The fixed right-center single-glass brightness HUD now starts its opacity and 12dp right-edge slide on the **first active left-side brightness gesture update**. Its entrance takes just **90ms** (previously 140ms), with meaningful visibility in the very first ~16ms animation frame. Brightness itself remains controlled by the same left edge gesture.
- Once the finger is released, **hold the full HUD visible for 1,500ms** before the existing 260ms reverse fade/slide. Every new active swipe cancels the pending hide so the indicator stays responsive.
- The original 8×98dp one-layer clear glass shell with black liquid, fixed right-center placement, slosh, 0/100% elastic extension, and boundary haptic remain unchanged.
- App ID, release-signing identity, offline downloads, reading progress, chapter positions, and all other reading gestures remain unchanged.

## 2.2.15 · Fixed right-center HUD and elastic brightness limits

- Retains the one-layer translucent glass with pure-black liquid, now a fixed **8×98dp** capsule at the **right-hand vertical midpoint** (9dp from edge), wider and taller than v2.2.14. The 20dp left-side brightness gesture remains unchanged; HUD never follows finger position.
- Entrance from the physical right edge (18dp slide plus 140ms fade), then 400ms linger on release and 260ms fade/12dp retreat to the right.
- Reaching **0% or 100%** triggers the reader's existing `HapticCue.boundary` vibration **once per newly reached boundary**, plus a 19%-height elastic stretch on the *same glass/fluid object* (135ms extension, 210ms recoil). At maximum the top extends; at minimum the bottom extends. Returning to an interior brightness re-arms the effect.
- No extra layer, visible percentage, added touch target, or change to books, chapter reading, downloads, retry logic, app ID or fixed signing certificate.
- Widget regressions cover the rightward entrance, fixed center alignment, max/min limit pulse and reduced-motion semantics.

## 2.2.14 · Single transparent-glass edge liquid HUD

- Replaces the center brightness capsule with **one** 4×72dp transparent glass silhouette, 7dp in from the left screen edge. The glass remains translucent so the underlying paper is visible; a **pure black** liquid fills the very same silhouette from below, independent of theme. One subtle 0.6dp contour; absolutely no nested track, outer card, second shell or green fill.
- Removes the visible brightness percentage entirely (the current percent remains in the screen-reader semantics for accessibility).
- Positions the read-only HUD at the active finger's vertical position (within status/navigation safe boundaries) without intercepting gestures, scrolling, page turns or taps. The original 20dp left-side brightness gesture stays unchanged.
- 140ms ease-out fade/4dp slide/0.96→1 vertical settle on entry; a small spring/meniscus follow while sliding; 400ms hold after release, then 260ms fade/2dp retreat.
- No changes to the book reader engine, offline caches, download concurrency, retry policy, package id or release signing certificate.

## 2.2.13 · Compact monochrome brightness HUD

- The reading brightness indicator is now **one** 26×83dp capsule, approximately half the previous fluid bar's width and height. No outer translucent white card, second inset tank, padding plate or shadow.
- Liquid uses black/white only, retaining the spring slosh and velocity-dependent meniscus; percent text is a centered 10.5sp label in the exact same 26dp width beneath the capsule.
- The overlay receives an initial brightness value immediately from the accepted vertical edge drag, before an asynchronous Android brightness read. A 190ms ease-out opacity animation starts right away, with the existing ~900ms linger and ~300ms fade-out retained on release.
- The invisible 20dp reading-page touch strip and the underlying reader brightness/window setting stay unchanged. No modification to chapters, downloads, retry scheduling or signing identity.
- Widget tests cover compact geometry, caption width, non-instant fade, and dark/light monotone presentation.

## 2.2.12 FMV liquid brightness indicator and lower reading footer

- FMV-GAUGE-SLOSH-001: central fixed translucent vertical vessel; the liquid height follows brightness with a damped velocity-driven meniscus and the exact numerical percentage below. Only shown while adjusting through the existing invisible 20dp left-edge swipe; fades after 900ms. Reduced-motion mode skips inertial sloshing.
- Gauge is read-only and IgnorePointer; no permanent bar or new gesture recognizer, and no changes to the native brightness control or download worker.
- Scrolling-reader chapter name and progress are lowered by around 5dp, still at least 3dp above Android's navigation gesture inset. Horizontal labels remain aligned to original margins.
- Fixed app identity/signing and all existing reading records retained, versionCode 23.

## 2.2.11 reading-first startup and invisible left-edge brightness

- On the first launch after upgrading, enable the existing "open the last reading" preference. The app opens the last book's actual saved chapter and paragraph using its native reader loader; an empty reading history still opens the shelf normally. External file-open intents and reading widgets retain precedence.
- Enable the built-in 20dp invisible left-edge vertical brightness gesture only while reading, with no slider or floating bar. Swipe up to brighten and down to dim; native window brightness resets to the system value when leaving the reader. Existing chapter swipes and tap gestures outside the narrow edge remain intact.
- This is a one-time preference migration: both settings can subsequently be disabled in the existing Settings/Reader tools menus without being forced on again. Keep all existing font, brightness, paging, and gesture preferences.
- Preserve applicationId `com.c666249.arc_reader`, fixed signing certificate, existing books and saved progress; no change to chapter downloader or retries.

## 2.2.10 compact retry settings icon

The download center now shows only the slider/settings icon in the summary row. The existing menu morph, touch target, and accessibility label remain unchanged. No download scheduling, retry or throughput logic changes.

## 2.2.9 native glass retry settings entry

- Fold the large retry configuration panel into a compact "重试设置" control at the upper right of the overall-download-progress card.
- Tap the native glass icon to morph a menu directly from its real anchored surface, reusing GlassMenuAnchor, showGlassMenu, GlassMenuItem and ArchiveMotionScope (including reverse animation).
- Both retry modes, the 5–60 second slider, auto retry, manual retry, and all existing task data remain intact. No network or download-worker changes.
- Add UI regression checks for the collapsed entry and its opening/closing menu.
- Android package and signing identity unchanged, versionCode 20.

## 2.2.8 persistent auto retry and user-configurable cooldown

- Offline chapter tasks now remain queued or waiting after any failure; they re-attempt until the user explicitly pauses or removes them, persisting their next retry timestamp and failure count.
- Download center offers server-aware exponential retry versus a user-set fixed 5–60 second retry interval (default 30 seconds). Failed tasks show a countdown and an immediate retry action.
- Both modes leave the original successful download path untouched (650 ms existing host pacing, two existing workers), preserving download throughput on healthy sources.
- HTTP 429 Retry-After remains respected even with a user-entered interval; the app cannot guarantee that a host rejecting requests will become available.
- Pending tasks are restored automatically when the app relaunches; work only continues while Android keeps the Flutter process alive, not after a system force-stop. Package ID and release-signing certificate unchanged, versionCode 19.

## 2.2.7 anchored menus and resilient downloads

- The detail-page EPUB/TXT format chooser now morphs out of the actual top-right glass button using GlassMenuAnchor and preferBelow, instead of centering around the entire page.
- A shared, per-host 650ms initial request schedule adapts after HTTP 429 and temporary 502/503/504, respecting Retry-After in both forms.
- The queue uses two bounded workers and up to five attempts for transient errors; after persistent host errors, saves progress and pauses instead of losing partial chapters.
- Download center displays a neutral automatic-cooldown/retry message. Same package and fixed-signing identity with versionCode 18.

## 2.2.6 unified download chooser

- The online novel detail page's cloud-download button now opens the same EPUB/TXT glass menu as the chapter-list page, rather than silently queuing EPUB.
- The choice is passed to the resumable download task; dismissing the menu creates no task.
- Previously downloaded chapters, offline library, package name and fixed signing certificate remain unchanged; Android version code increases to 17.

## 2.2.5 faster offline books

- Download menu allows choosing EPUB (default recommendation) or TXT, persisted per task across relaunches. Both formats remain exportable from the download center.
- Four bounded parallel chapter workers, a 180 ms same-host request spacing, and shared backoff for HTTP 429/503 responses.
- Replaces repeated growable byte-list copies with a bounded BytesBuilder for chapter response streaming; retains 3 MiB response and 45 MiB book size limits.
- Keeps offline books and chapter checkpoints in app-private storage; no extra public Downloads-folder copy or repeated folder picker.
- Version 2.2.5+16 preserves package and signing certificate identity. CI may emit an UNSIGNED staging APK until release secrets are configured; sign with the backed-up fixed release keystore before installation.

## 2.2.4 download pipeline
- Three bounded concurrent chapter workers with a paced single-host request queue.
- Resume scans actual chapter files, persists one shared checkpoint per eight completed chapters, and writes each chapter atomically.
- One failed chapter retains successfully downloaded siblings and allows retry.

- Book-source manager adds explicit bulk enable/disable for compatible sources, preserving per-source overrides and disallowing unsupported rules.
- Prioritizes the three tested built-in adapters over unverified community rules; brand popularity never counts as an online functionality test.

- Search feeds now request at most six enabled source adapters per batch and load further source batches as the user scrolls, instead of firing thousands of requests upfront.
- Result pagination retains each batch separately, so the next page can contain fewer than 20 items without skipping results. Existing loading animations remain in use.

- The existing search results scrolling now prefetches within 900 px (or 1.25 viewports) of the end, avoiding last-moment pauses before the next source batch.
