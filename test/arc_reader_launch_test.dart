import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wenku8_flutter/arc_reader_launch.dart';
import 'package:wenku8_flutter/library_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('existing installs open the last reader and enable silent edge control',
      () async {
    final state = await LibraryState.load();
    addTearDown(state.dispose);
    expect(state.openRecentOnLaunch, isFalse);
    expect(state.readerPreferences.edgeBrightness, isFalse);

    await ArcReaderLaunch.initialize(state);
    expect(state.openRecentOnLaunch, isTrue);
    expect(state.readerPreferences.edgeBrightness, isTrue);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(ArcReaderLaunch.migratedKey), isTrue);
    // A second startup must respect the user's later manual preferences.
    await state.setOpenRecentOnLaunch(false);
    await state.setReaderPreferences(
      state.readerPreferences.copyWith(edgeBrightness: false),
    );
    await ArcReaderLaunch.initialize(state);
    expect(state.openRecentOnLaunch, isFalse);
    expect(state.readerPreferences.edgeBrightness, isFalse);
  });

  test('migration preserves all existing brightness, pagination and styling',
      () async {
    final state = await LibraryState.load();
    addTearDown(state.dispose);
    final old = state.readerPreferences.copyWith(
      brightness: .43,
      pageSpeed: state.readerPreferences.pageSpeed,
      hideSystemStatus: true,
    );
    await state.setReaderPreferences(old);
    await ArcReaderLaunch.initialize(state);
    final next = state.readerPreferences;
    expect(next.brightness, .43);
    expect(next.hideSystemStatus, isTrue);
    expect(next.edgeBrightness, isTrue);
    expect(next.mode, old.mode);
    expect(next.pageSpeed, old.pageSpeed);
  });
}
