"""Restore the files missing from the public Wenku8 Flutter v0.5.6 snapshot."""
from pathlib import Path
from shutil import copy2, copytree
import sys

upstream, source, artwork = map(Path, sys.argv[1:])
modules = (
    "epub_rich_layout",
    "lan_handoff_widgets",
    "lan_reading_page",
    "lan_reading_sync",
    "listening/custom_tts",
    "listening/custom_tts_page",
    "listening/enhancement",
    "listening/enhancement_controls",
    "local_book_batch_page",
    "local_book_scanner",
    "local_import_batch",
    "local_scan_page",
    "local_scan_selection",
    "portable_book_prepare",
    "reader_paper_geometry",
    "reading_report_page",
    "reading_widget_reference",
    "reading_widget_reference_capture",
    "reading_widget_skin",
    "reading_widget_skin_picker",
)
for module in modules:
    path = Path("lib") / f"{module}.dart"
    target = upstream / path
    if target.exists():
        raise SystemExit(f"Unexpected upstream file: {path}")
    target.parent.mkdir(parents=True, exist_ok=True)
    copy2(source / path, target)
native_modules = (
    "BookArchiveImport",
    "BookFolderIndex",
    "BookFolderScanner",
    "BookMarkupImport",
    "BookPdfImport",
    "BookRtfImport",
    "CustomSpeechConfigPlugin",
    "LanDiscoveryPlugin",
    "LanReadingConfigPlugin",
    "ListeningEnhancementPlugin",
)
native = Path("android/app/src/main/kotlin/org/mewx/wenku8_flutter")
for module in native_modules:
    path = native / f"{module}.kt"
    if (upstream / path).exists():
        raise SystemExit(f"Unexpected upstream file: {path}")
    copy2(source / path, upstream / path)
for directory in ("report", "reading_previews"):
    path = Path("assets") / directory
    copytree(artwork / path, upstream / path)
