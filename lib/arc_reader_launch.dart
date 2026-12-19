import 'package:shared_preferences/shared_preferences.dart';

import 'library_state.dart';

/// Enables reading-first startup and the existing invisible left-edge gesture
/// once per installation. Subsequent settings changes remain user-controlled.
abstract final class ArcReaderLaunch {
  static const migratedKey = 'arc_reader_reading_first_v2211';

  static Future<void> initialize(LibraryState state) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(migratedKey) == true) return;

    // LibraryState already resolves the most recent saved reading position.
    // Do not create a separate book ID or reset chapter/paragraph anchors.
    await state.setOpenRecentOnLaunch(true);
    if (!state.readerPreferences.edgeBrightness) {
      await state.setReaderPreferences(
        state.readerPreferences.copyWith(edgeBrightness: true),
      );
    }
    // Persist the marker last. A crash while writing preferences will safely
    // retry migration on the next launch.
    await prefs.setBool(migratedKey, true);
  }
}
