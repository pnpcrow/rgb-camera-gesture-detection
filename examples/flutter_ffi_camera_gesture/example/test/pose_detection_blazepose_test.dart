import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ffi_camera_gesture_example/movenet_multipose.dart';
import 'package:flutter_ffi_camera_gesture_example/pose_detection_blazepose.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pose_detection detector returns comparable frame results', () async {
    final ByteData yoloBytes = await rootBundle.load(
      'packages/pose_detection/assets/models/yolov8n_float32.tflite',
    );
    final ByteData landmarkBytes = await rootBundle.load(
      'packages/pose_detection/assets/models/pose_landmark_lite.tflite',
    );
    expect(yoloBytes.lengthInBytes, greaterThan(0));
    expect(landmarkBytes.lengthInBytes, greaterThan(0));

    final PoseDetectionBlazePoseDetector detector =
        PoseDetectionBlazePoseDetector(maxPeople: 2);
    await detector.initialize();
    try {
      final PoseFrameResult result = await detector.processBgr(
        bgr: Uint8List(256 * 256 * 3),
        width: 256,
        height: 256,
        scaleDivisor: 4,
        timestampMicros: 0,
      );

      expect(result.detectorName, contains('pose_detection'));
      expect(result.landmarksPerPerson, 33);
      expect(result.maxPeople, 2);
      expect(result.people.length, lessThanOrEqualTo(2));
      expect(result.inferenceMicros, greaterThanOrEqualTo(0));
    } finally {
      await detector.close();
    }
  });
}
