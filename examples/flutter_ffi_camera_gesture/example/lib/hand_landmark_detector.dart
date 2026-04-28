import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:hand_detection/hand_detection.dart' as hd;

import 'movenet_multipose.dart';

class HandLandmarkDetection {
  const HandLandmarkDetection({
    required this.sourceRoi,
    required this.score,
    required this.shape,
    required this.shapeConfidence,
    required this.landmarks,
    required this.actionPoint,
  });

  final Rect sourceRoi;
  final double score;
  final HandShape shape;
  final double shapeConfidence;
  final List<Offset> landmarks;
  final Offset? actionPoint;
}

class HandLandmarkCropResult {
  const HandLandmarkCropResult({
    required this.detection,
    required this.inferenceMicros,
  });

  final HandLandmarkDetection? detection;
  final int inferenceMicros;
}

class HandLandmarkDetector {
  HandLandmarkDetector({
    this.enableGestures = true,
    this.threads = 2,
    this.detectorConf = 0.40,
    this.minLandmarkScore = 0.35,
    this.gestureMinConfidence = 0.45,
  });

  final bool enableGestures;
  final int threads;
  final double detectorConf;
  final double minLandmarkScore;
  final double gestureMinConfidence;

  hd.HandDetector? _detector;

  String get detectorName => enableGestures
      ? 'hand_detection landmarks + gestures'
      : 'hand_detection landmarks';

  String get modelVersion => hd.HandDetector.modelVersionFor(
    mode: hd.HandMode.boxesAndLandmarks,
    landmarkModel: hd.HandLandmarkModel.full,
    enableGestures: enableGestures,
  );

  Future<void> initialize() async {
    if (_detector != null) {
      return;
    }

    final hd.HandDetector detector = hd.HandDetector();
    final ByteData palmModel = await rootBundle.load(_palmModelAsset);
    final ByteData landmarkModel = await rootBundle.load(_landmarkModelAsset);
    ByteData? gestureEmbedder;
    ByteData? gestureClassifier;
    if (enableGestures) {
      gestureEmbedder = await rootBundle.load(_gestureEmbedderAsset);
      gestureClassifier = await rootBundle.load(_gestureClassifierAsset);
    }

    await detector.initializeFromBuffers(
      palmDetectionBytes: _bytes(palmModel),
      handLandmarkBytes: _bytes(landmarkModel),
      gestureEmbedderBytes: gestureEmbedder == null
          ? null
          : _bytes(gestureEmbedder),
      gestureClassifierBytes: gestureClassifier == null
          ? null
          : _bytes(gestureClassifier),
      mode: hd.HandMode.boxesAndLandmarks,
      landmarkModel: hd.HandLandmarkModel.full,
      detectorConf: detectorConf,
      maxDetections: 1,
      minLandmarkScore: minLandmarkScore,
      interpreterPoolSize: 1,
      performanceConfig: hd.PerformanceConfig.xnnpack(numThreads: threads),
      enableGestures: enableGestures,
      gestureMinConfidence: gestureMinConfidence,
    );
    _detector = detector;
  }

  Future<HandLandmarkCropResult> processBgrCrop({
    required Uint8List bgr,
    required int width,
    required int height,
    required Rect sourceRoi,
  }) async {
    final hd.HandDetector? detector = _detector;
    if (detector == null) {
      throw StateError('HandLandmarkDetector is not initialized');
    }
    if (width <= 0 || height <= 0 || bgr.lengthInBytes < width * height * 3) {
      throw ArgumentError('Invalid BGR hand crop dimensions');
    }

    final Stopwatch stopwatch = Stopwatch()..start();
    final List<hd.Hand> hands = await detector.detectFromMatBytes(
      bgr,
      width: width,
      height: height,
      matType: 16, // OpenCV CV_8UC3, BGR.
    );
    stopwatch.stop();
    if (hands.isEmpty) {
      return HandLandmarkCropResult(
        detection: null,
        inferenceMicros: stopwatch.elapsedMicroseconds,
      );
    }

    hands.sort((hd.Hand a, hd.Hand b) => b.score.compareTo(a.score));
    return HandLandmarkCropResult(
      detection: _convertHand(hands.first, width, height, sourceRoi),
      inferenceMicros: stopwatch.elapsedMicroseconds,
    );
  }

  Future<void> close() async {
    final hd.HandDetector? detector = _detector;
    _detector = null;
    await detector?.dispose();
  }

  HandLandmarkDetection _convertHand(
    hd.Hand hand,
    int width,
    int height,
    Rect sourceRoi,
  ) {
    final hd.GestureResult? gesture = hand.gesture;
    final HandShape shape = _shapeFromGesture(gesture?.type);
    final double shapeConfidence = gesture?.confidence ?? 0.0;
    final List<Offset> landmarks = <Offset>[
      for (final hd.HandLandmark landmark in hand.landmarks)
        _mapPoint(sourceRoi, landmark.x, landmark.y, width, height),
    ];

    return HandLandmarkDetection(
      sourceRoi: sourceRoi,
      score: hand.score.clamp(0.0, 1.0),
      shape: shape,
      shapeConfidence: shape == HandShape.unknown ? 0.0 : shapeConfidence,
      landmarks: landmarks,
      actionPoint: _actionPoint(hand, sourceRoi, width, height),
    );
  }

  Offset? _actionPoint(hd.Hand hand, Rect sourceRoi, int width, int height) {
    final hd.HandLandmark? indexTip = hand.getLandmark(
      hd.HandLandmarkType.indexFingerTip,
    );
    if (indexTip != null) {
      return _mapPoint(sourceRoi, indexTip.x, indexTip.y, width, height);
    }

    final hd.HandLandmark? thumbTip = hand.getLandmark(
      hd.HandLandmarkType.thumbTip,
    );
    if (thumbTip != null) {
      return _mapPoint(sourceRoi, thumbTip.x, thumbTip.y, width, height);
    }

    final hd.Point center = hand.boundingBox.center;
    return _mapPoint(sourceRoi, center.x, center.y, width, height);
  }

  Offset _mapPoint(Rect sourceRoi, double x, double y, int width, int height) {
    final double nx = (x / math.max(1, width)).clamp(0.0, 1.0);
    final double ny = (y / math.max(1, height)).clamp(0.0, 1.0);
    return Offset(
      (sourceRoi.left + nx * sourceRoi.width).clamp(0.0, 1.0),
      (sourceRoi.top + ny * sourceRoi.height).clamp(0.0, 1.0),
    );
  }

  HandShape _shapeFromGesture(hd.GestureType? type) {
    return switch (type) {
      hd.GestureType.closedFist => HandShape.closedFist,
      hd.GestureType.openPalm => HandShape.openPalm,
      hd.GestureType.pointingUp => HandShape.pointingUp,
      hd.GestureType.thumbDown => HandShape.thumbDown,
      hd.GestureType.thumbUp => HandShape.thumbUp,
      hd.GestureType.victory => HandShape.victory,
      hd.GestureType.iLoveYou => HandShape.iLoveYou,
      hd.GestureType.unknown || null => HandShape.unknown,
    };
  }
}

Uint8List _bytes(ByteData data) {
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

const String _palmModelAsset =
    'packages/hand_detection/assets/models/hand_detection.tflite';
const String _landmarkModelAsset =
    'packages/hand_detection/assets/models/hand_landmark_full.tflite';
const String _gestureEmbedderAsset =
    'packages/hand_detection/assets/models/gesture_embedder.tflite';
const String _gestureClassifierAsset =
    'packages/hand_detection/assets/models/canned_gesture_classifier.tflite';
