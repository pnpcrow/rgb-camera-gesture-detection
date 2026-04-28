import 'dart:ffi' as ffi;

import 'package:ffi/ffi.dart' as package_ffi;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ffi_camera_gesture_example/movenet_multipose.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('MoveNet detector runs inside the worker isolate', () async {
    final MoveNetMultiPoseDetector detector = MoveNetMultiPoseDetector();
    final ffi.Pointer<ffi.Uint8> rgb = package_ffi.calloc<ffi.Uint8>(
      256 * 256 * 3,
    );
    await detector.initialize();
    try {
      final PoseFrameResult result = await detector.processRgb(
        rgbAddress: rgb.address,
        rgbLength: 256 * 256 * 3,
        width: 256,
        height: 256,
        scaleDivisor: 4,
        timestampMicros: 0,
      );

      expect(result.inputWidth, 256);
      expect(result.inputHeight, 256);
      expect(result.inferenceMicros, greaterThanOrEqualTo(0));
      expect(result.people.length, lessThanOrEqualTo(6));
    } finally {
      package_ffi.calloc.free(rgb);
      await detector.close();
    }
  });
}
