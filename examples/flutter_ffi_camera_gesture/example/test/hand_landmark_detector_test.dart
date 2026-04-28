import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ffi_camera_gesture_example/hand_landmark_detector.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('hand_detection detector returns crop results', () async {
    final ByteData palmBytes = await rootBundle.load(
      'packages/hand_detection/assets/models/hand_detection.tflite',
    );
    final ByteData landmarkBytes = await rootBundle.load(
      'packages/hand_detection/assets/models/hand_landmark_full.tflite',
    );
    final ByteData embedderBytes = await rootBundle.load(
      'packages/hand_detection/assets/models/gesture_embedder.tflite',
    );
    final ByteData classifierBytes = await rootBundle.load(
      'packages/hand_detection/assets/models/canned_gesture_classifier.tflite',
    );
    expect(palmBytes.lengthInBytes, greaterThan(0));
    expect(landmarkBytes.lengthInBytes, greaterThan(0));
    expect(embedderBytes.lengthInBytes, greaterThan(0));
    expect(classifierBytes.lengthInBytes, greaterThan(0));

    final HandLandmarkDetector detector = HandLandmarkDetector();
    await detector.initialize();
    try {
      final HandLandmarkCropResult result = await detector.processBgrCrop(
        bgr: Uint8List(224 * 224 * 3),
        width: 224,
        height: 224,
        sourceRoi: const Rect.fromLTWH(0.25, 0.25, 0.25, 0.25),
      );

      expect(detector.detectorName, contains('hand_detection'));
      expect(detector.modelVersion, contains('hand_detection:3.0.0'));
      expect(result.inferenceMicros, greaterThanOrEqualTo(0));
      if (result.detection case final detection?) {
        expect(detection.landmarks.length, anyOf(0, 21));
      }
    } finally {
      await detector.close();
    }
  });
}
