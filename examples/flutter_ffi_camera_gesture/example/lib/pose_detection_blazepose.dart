import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:pose_detection/pose_detection.dart' as pd;

import 'movenet_multipose.dart';

class PoseDetectionBlazePoseDetector {
  PoseDetectionBlazePoseDetector({
    this.maxPeople = 10,
    this.threads = 2,
    this.detectorConf = 0.45,
    this.minLandmarkScore = 0.35,
    this.landmarkModel = pd.PoseLandmarkModel.lite,
  });

  final int maxPeople;
  final int threads;
  final double detectorConf;
  final double minLandmarkScore;
  final pd.PoseLandmarkModel landmarkModel;

  pd.PoseDetector? _detector;
  int _frameIndex = 0;

  Future<void> initialize() async {
    if (_detector != null) {
      return;
    }

    final pd.PoseDetector detector = pd.PoseDetector();
    final ByteData yoloModel = await rootBundle.load(_yoloModelAsset);
    final ByteData landmarkModelBytes = await rootBundle.load(
      _landmarkModelAsset(landmarkModel),
    );
    await detector.initializeFromBuffers(
      yoloBytes: yoloModel.buffer.asUint8List(
        yoloModel.offsetInBytes,
        yoloModel.lengthInBytes,
      ),
      landmarkBytes: landmarkModelBytes.buffer.asUint8List(
        landmarkModelBytes.offsetInBytes,
        landmarkModelBytes.lengthInBytes,
      ),
      mode: pd.PoseMode.boxesAndLandmarks,
      landmarkModel: landmarkModel,
      detectorConf: detectorConf,
      detectorIou: 0.45,
      maxDetections: maxPeople,
      minLandmarkScore: minLandmarkScore,
      interpreterPoolSize: 1,
      performanceConfig: pd.PerformanceConfig.xnnpack(numThreads: threads),
    );
    _detector = detector;
  }

  Future<PoseFrameResult> processBgr({
    required Uint8List bgr,
    required int width,
    required int height,
    required int scaleDivisor,
    required int timestampMicros,
  }) async {
    final pd.PoseDetector? detector = _detector;
    if (detector == null) {
      throw StateError('PoseDetectionBlazePoseDetector is not initialized');
    }
    if (width <= 0 || height <= 0 || bgr.lengthInBytes < width * height * 3) {
      throw ArgumentError('Invalid BGR sample dimensions');
    }

    final Stopwatch stopwatch = Stopwatch()..start();
    final List<pd.Pose> poses = await detector.detectFromMatBytes(
      bgr,
      width: width,
      height: height,
      matType: 16, // OpenCV CV_8UC3, BGR.
    );
    stopwatch.stop();
    _frameIndex += 1;

    final List<PosePerson> people = <PosePerson>[
      for (int i = 0; i < math.min(maxPeople, poses.length); i += 1)
        _convertPose(i, poses[i], width, height),
    ]..sort((PosePerson a, PosePerson b) => b.score.compareTo(a.score));

    return PoseFrameResult(
      detectorName: 'pose_detection YOLOv8n + BlazePose ${landmarkModel.name}',
      modelVersion: pd.PoseDetector.modelVersionFor(
        mode: pd.PoseMode.boxesAndLandmarks,
        landmarkModel: landmarkModel,
      ),
      frameIndex: _frameIndex,
      frameWidth: width,
      frameHeight: height,
      scaleDivisor: scaleDivisor,
      inputWidth: width,
      inputHeight: height,
      landmarksPerPerson: 33,
      maxPeople: maxPeople,
      people: <PosePerson>[
        for (int i = 0; i < people.length; i += 1)
          PosePerson(
            index: i,
            score: people[i].score,
            box: people[i].box,
            keypoints: people[i].keypoints,
            hands: people[i].hands,
          ),
      ],
      inferenceMicros: stopwatch.elapsedMicroseconds,
    );
  }

  void reset() {
    _frameIndex = 0;
  }

  Future<void> close() async {
    final pd.PoseDetector? detector = _detector;
    _detector = null;
    await detector?.dispose();
  }

  PosePerson _convertPose(int index, pd.Pose pose, int width, int height) {
    final List<PoseKeypoint> keypoints = <PoseKeypoint>[
      for (final BodyKeypoint type in BodyKeypoint.values)
        _convertKeypoint(type, pose, width, height),
    ];
    return PosePerson(
      index: index,
      score: pose.score.clamp(0.0, 1.0),
      box: _convertBox(pose.boundingBox, width, height),
      keypoints: keypoints,
      hands: <HandRegion>[
        if (_handRegion(keypoints, isLeft: true) case final HandRegion hand)
          hand,
        if (_handRegion(keypoints, isLeft: false) case final HandRegion hand)
          hand,
      ],
    );
  }

  PoseKeypoint _convertKeypoint(
    BodyKeypoint type,
    pd.Pose pose,
    int width,
    int height,
  ) {
    final pd.PoseLandmarkType? sourceType = _landmarkMap[type];
    final pd.PoseLandmark? landmark = sourceType == null
        ? null
        : pose.getLandmark(sourceType);
    if (landmark == null) {
      return PoseKeypoint(type: type, x: 0.0, y: 0.0, score: 0.0);
    }

    return PoseKeypoint(
      type: type,
      x: (landmark.x / width).clamp(0.0, 1.0),
      y: (landmark.y / height).clamp(0.0, 1.0),
      score: landmark.visibility.clamp(0.0, 1.0),
    );
  }

  Rect _convertBox(pd.BoundingBox box, int width, int height) {
    return Rect.fromLTRB(
      (box.left / width).clamp(0.0, 1.0),
      (box.top / height).clamp(0.0, 1.0),
      (box.right / width).clamp(0.0, 1.0),
      (box.bottom / height).clamp(0.0, 1.0),
    );
  }

  HandRegion? _handRegion(
    List<PoseKeypoint> keypoints, {
    required bool isLeft,
  }) {
    final PoseKeypoint shoulder =
        keypoints[isLeft
            ? BodyKeypoint.leftShoulder.index
            : BodyKeypoint.rightShoulder.index];
    final PoseKeypoint elbow =
        keypoints[isLeft
            ? BodyKeypoint.leftElbow.index
            : BodyKeypoint.rightElbow.index];
    final PoseKeypoint wrist =
        keypoints[isLeft
            ? BodyKeypoint.leftWrist.index
            : BodyKeypoint.rightWrist.index];

    final double confidence =
        (shoulder.score * 0.25 + elbow.score * 0.25 + wrist.score * 0.5).clamp(
          0.0,
          1.0,
        );
    if (confidence < 0.22 || wrist.score < 0.20) {
      return null;
    }

    final double armLength = math.max(
      _distance(shoulder, elbow) + _distance(elbow, wrist),
      0.06,
    );
    final double roiSize = (armLength * 0.38).clamp(0.07, 0.20);
    final Rect roi = Rect.fromCenter(
      center: Offset(wrist.x, wrist.y),
      width: roiSize,
      height: roiSize,
    );

    return HandRegion(
      isLeft: isLeft,
      pose: _coarseHandPose(shoulder, elbow, wrist),
      confidence: confidence,
      roi: _clampRect(roi),
    );
  }

  CoarseHandPose _coarseHandPose(
    PoseKeypoint shoulder,
    PoseKeypoint elbow,
    PoseKeypoint wrist,
  ) {
    if (wrist.score < 0.25 || elbow.score < 0.20) {
      return CoarseHandPose.unknown;
    }

    final double dx = wrist.x - shoulder.x;
    final double dy = wrist.y - shoulder.y;
    final double absX = dx.abs();
    final double absY = dy.abs();

    if (wrist.y < shoulder.y - 0.08) {
      return CoarseHandPose.raised;
    }
    if (absX > absY && absX > 0.10) {
      return dx < 0.0
          ? CoarseHandPose.extendedLeft
          : CoarseHandPose.extendedRight;
    }
    if (absY > 0.12) {
      return dy < 0.0 ? CoarseHandPose.extendedUp : CoarseHandPose.extendedDown;
    }
    return CoarseHandPose.visible;
  }

  double _distance(PoseKeypoint a, PoseKeypoint b) {
    final double dx = a.x - b.x;
    final double dy = a.y - b.y;
    return math.sqrt(dx * dx + dy * dy);
  }

  Rect _clampRect(Rect rect) {
    final double left = rect.left.clamp(0.0, 1.0);
    final double top = rect.top.clamp(0.0, 1.0);
    final double right = rect.right.clamp(0.0, 1.0);
    final double bottom = rect.bottom.clamp(0.0, 1.0);
    return Rect.fromLTRB(left, top, right, bottom);
  }
}

const Map<BodyKeypoint, pd.PoseLandmarkType> _landmarkMap =
    <BodyKeypoint, pd.PoseLandmarkType>{
      BodyKeypoint.nose: pd.PoseLandmarkType.nose,
      BodyKeypoint.leftEye: pd.PoseLandmarkType.leftEye,
      BodyKeypoint.rightEye: pd.PoseLandmarkType.rightEye,
      BodyKeypoint.leftEar: pd.PoseLandmarkType.leftEar,
      BodyKeypoint.rightEar: pd.PoseLandmarkType.rightEar,
      BodyKeypoint.leftShoulder: pd.PoseLandmarkType.leftShoulder,
      BodyKeypoint.rightShoulder: pd.PoseLandmarkType.rightShoulder,
      BodyKeypoint.leftElbow: pd.PoseLandmarkType.leftElbow,
      BodyKeypoint.rightElbow: pd.PoseLandmarkType.rightElbow,
      BodyKeypoint.leftWrist: pd.PoseLandmarkType.leftWrist,
      BodyKeypoint.rightWrist: pd.PoseLandmarkType.rightWrist,
      BodyKeypoint.leftHip: pd.PoseLandmarkType.leftHip,
      BodyKeypoint.rightHip: pd.PoseLandmarkType.rightHip,
      BodyKeypoint.leftKnee: pd.PoseLandmarkType.leftKnee,
      BodyKeypoint.rightKnee: pd.PoseLandmarkType.rightKnee,
      BodyKeypoint.leftAnkle: pd.PoseLandmarkType.leftAnkle,
      BodyKeypoint.rightAnkle: pd.PoseLandmarkType.rightAnkle,
    };

const String _yoloModelAsset =
    'packages/pose_detection/assets/models/yolov8n_float32.tflite';

String _landmarkModelAsset(pd.PoseLandmarkModel model) =>
    'packages/pose_detection/assets/models/pose_landmark_${model.name}.tflite';
