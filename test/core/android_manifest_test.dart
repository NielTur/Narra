import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('main AndroidManifest declares INTERNET, ACCESS_NETWORK_STATE, and TTS_SERVICE query', () {
    final File manifestFile = File('android/app/src/main/AndroidManifest.xml');
    expect(manifestFile.existsSync(), isTrue);

    final String xml = manifestFile.readAsStringSync();
    expect(
      xml,
      contains('android.permission.INTERNET'),
      reason: 'Release builds require INTERNET permission in main AndroidManifest.xml for optional Gemini API/TTS.',
    );
    expect(
      xml,
      contains('android.permission.ACCESS_NETWORK_STATE'),
    );
    expect(
      xml,
      contains('android.intent.action.TTS_SERVICE'),
      reason: 'Android 11+ requires TTS_SERVICE package visibility query.',
    );
  });
}
