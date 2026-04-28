import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'flutter_ffi_camera_gesture_bindings_generated.dart' as native;

const String _libName = 'flutter_ffi_camera_gesture';

final DynamicLibrary _dylib = () {
  if (Platform.isMacOS || Platform.isIOS) {
    return DynamicLibrary.open('$_libName.framework/$_libName');
  }
  if (Platform.isAndroid || Platform.isLinux) {
    return DynamicLibrary.open('lib$_libName.so');
  }
  if (Platform.isWindows) {
    return DynamicLibrary.open('$_libName.dll');
  }
  throw UnsupportedError('Unknown platform: ${Platform.operatingSystem}');
}();

final native.FlutterFfiCameraGestureBindings _bindings =
    native.FlutterFfiCameraGestureBindings(_dylib);

String detectorVersion() {
  return _bindings.gesture_detector_version().cast<Utf8>().toDartString();
}

enum GestureLabel {
  idle,
  present,
  moveLeft,
  moveRight,
  moveUp,
  moveDown,
  wave,
  hold,
}

GestureLabel _labelFromNative(int value) {
  if (value >= 0 && value < GestureLabel.values.length) {
    return GestureLabel.values[value];
  }
  return GestureLabel.idle;
}

class GestureDetection {
  const GestureDetection({
    required this.frameIndex,
    required this.frameWidth,
    required this.frameHeight,
    required this.scaleDivisor,
    required this.active,
    required this.label,
    required this.confidence,
    required this.centerX,
    required this.centerY,
    required this.boxLeft,
    required this.boxTop,
    required this.boxRight,
    required this.boxBottom,
    required this.motionX,
    required this.motionY,
    required this.motionScore,
    required this.meanLuma,
  });

  factory GestureDetection.fromNative(native.GestureFrameResult result) {
    return GestureDetection(
      frameIndex: result.frame_index,
      frameWidth: result.frame_width,
      frameHeight: result.frame_height,
      scaleDivisor: result.scale_divisor,
      active: result.active != 0,
      label: _labelFromNative(result.gesture),
      confidence: result.confidence,
      centerX: result.center_x,
      centerY: result.center_y,
      boxLeft: result.box_left,
      boxTop: result.box_top,
      boxRight: result.box_right,
      boxBottom: result.box_bottom,
      motionX: result.motion_x,
      motionY: result.motion_y,
      motionScore: result.motion_score,
      meanLuma: result.mean_luma,
    );
  }

  final int frameIndex;
  final int frameWidth;
  final int frameHeight;
  final int scaleDivisor;
  final bool active;
  final GestureLabel label;
  final double confidence;
  final double centerX;
  final double centerY;
  final double boxLeft;
  final double boxTop;
  final double boxRight;
  final double boxBottom;
  final double motionX;
  final double motionY;
  final double motionScore;
  final double meanLuma;

  String get labelText {
    return switch (label) {
      GestureLabel.idle => 'idle',
      GestureLabel.present => 'present',
      GestureLabel.moveLeft => 'move left',
      GestureLabel.moveRight => 'move right',
      GestureLabel.moveUp => 'move up',
      GestureLabel.moveDown => 'move down',
      GestureLabel.wave => 'wave',
      GestureLabel.hold => 'hold',
    };
  }
}

class NativeGestureDetector {
  NativeGestureDetector() : _handle = _bindings.gesture_detector_create() {
    if (_handle == nullptr) {
      throw StateError('gesture_detector_create returned nullptr');
    }
  }

  Pointer<native.GestureDetector> _handle;
  bool _disposed = false;

  void reset() {
    _ensureAlive();
    _bindings.gesture_detector_reset(_handle);
  }

  GestureDetection processLuma({
    required Uint8List luma,
    required int width,
    required int height,
    required int rowStride,
    required int scaleDivisor,
    required int timestampMicros,
  }) {
    _ensureAlive();
    if (width <= 0 || height <= 0 || rowStride < width) {
      throw ArgumentError('Invalid luma dimensions');
    }
    final int requiredBytes = rowStride * height;
    if (luma.lengthInBytes < requiredBytes) {
      throw ArgumentError('Luma buffer is smaller than rowStride * height');
    }

    final Pointer<Uint8> nativeLuma = calloc<Uint8>(requiredBytes);
    final Pointer<native.GestureFrameResult> nativeResult =
        calloc<native.GestureFrameResult>();

    try {
      nativeLuma
          .asTypedList(requiredBytes)
          .setAll(
            0,
            luma.buffer.asUint8List(luma.offsetInBytes, requiredBytes),
          );
      final int status = _bindings.gesture_detector_process_luma(
        _handle,
        nativeLuma,
        width,
        height,
        rowStride,
        scaleDivisor,
        timestampMicros,
        nativeResult,
      );
      if (status != 0) {
        throw StateError('gesture_detector_process_luma failed: $status');
      }
      return GestureDetection.fromNative(nativeResult.ref);
    } finally {
      calloc.free(nativeLuma);
      calloc.free(nativeResult);
    }
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _bindings.gesture_detector_destroy(_handle);
    _handle = nullptr;
    _disposed = true;
  }

  void _ensureAlive() {
    if (_disposed) {
      throw StateError('NativeGestureDetector has been disposed');
    }
  }
}
