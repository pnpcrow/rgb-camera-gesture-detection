import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_litert/flutter_litert.dart';
import 'package:flutter/services.dart';

const String moveNetMultiPoseModelAsset =
    'assets/models/movenet_multipose_lightning_tflite_float16_1.tflite';

enum BodyKeypoint {
  nose,
  leftEye,
  rightEye,
  leftEar,
  rightEar,
  leftShoulder,
  rightShoulder,
  leftElbow,
  rightElbow,
  leftWrist,
  rightWrist,
  leftHip,
  rightHip,
  leftKnee,
  rightKnee,
  leftAnkle,
  rightAnkle,
}

enum CoarseHandPose {
  unknown,
  visible,
  raised,
  extendedLeft,
  extendedRight,
  extendedUp,
  extendedDown,
}

enum HandShape {
  unknown,
  openPalmCandidate,
  fistCandidate,
  pointingCandidate,
  openPalm,
  closedFist,
  pointingUp,
  thumbDown,
  thumbUp,
  victory,
  iLoveYou,
}

class PoseKeypoint {
  const PoseKeypoint({
    required this.type,
    required this.x,
    required this.y,
    required this.score,
  });

  final BodyKeypoint type;
  final double x;
  final double y;
  final double score;

  bool get isVisible => score >= 0.25;
}

class HandRegion {
  const HandRegion({
    required this.isLeft,
    required this.pose,
    required this.confidence,
    required this.roi,
    this.shape = HandShape.unknown,
    this.shapeConfidence = 0.0,
    this.actionPoint,
    this.detailScore = 0.0,
    this.landmarks = const <Offset>[],
  });

  final bool isLeft;
  final CoarseHandPose pose;
  final double confidence;
  final Rect roi;
  final HandShape shape;
  final double shapeConfidence;
  final Offset? actionPoint;
  final double detailScore;
  final List<Offset> landmarks;

  String get label {
    final String side = isLeft ? 'L' : 'R';
    if (shape != HandShape.unknown && shapeConfidence >= 0.35) {
      final String shapeName = switch (shape) {
        HandShape.unknown => 'unknown',
        HandShape.openPalmCandidate => 'palm?',
        HandShape.fistCandidate => 'fist?',
        HandShape.pointingCandidate => 'point?',
        HandShape.openPalm => 'palm',
        HandShape.closedFist => 'fist',
        HandShape.pointingUp => 'point',
        HandShape.thumbDown => 'thumbDown',
        HandShape.thumbUp => 'thumbUp',
        HandShape.victory => 'victory',
        HandShape.iLoveYou => 'iLoveYou',
      };
      return '$side $shapeName ${(shapeConfidence * 100).toStringAsFixed(0)}%';
    }

    final String name = switch (pose) {
      CoarseHandPose.unknown => 'unknown',
      CoarseHandPose.visible => 'hand',
      CoarseHandPose.raised => 'raised',
      CoarseHandPose.extendedLeft => 'left',
      CoarseHandPose.extendedRight => 'right',
      CoarseHandPose.extendedUp => 'up',
      CoarseHandPose.extendedDown => 'down',
    };
    return '$side $name';
  }

  HandRegion copyWith({
    CoarseHandPose? pose,
    double? confidence,
    Rect? roi,
    HandShape? shape,
    double? shapeConfidence,
    Offset? actionPoint,
    bool clearActionPoint = false,
    double? detailScore,
    List<Offset>? landmarks,
    bool clearLandmarks = false,
  }) {
    return HandRegion(
      isLeft: isLeft,
      pose: pose ?? this.pose,
      confidence: confidence ?? this.confidence,
      roi: roi ?? this.roi,
      shape: shape ?? this.shape,
      shapeConfidence: shapeConfidence ?? this.shapeConfidence,
      actionPoint: clearActionPoint ? null : actionPoint ?? this.actionPoint,
      detailScore: detailScore ?? this.detailScore,
      landmarks: clearLandmarks
          ? const <Offset>[]
          : landmarks ?? this.landmarks,
    );
  }
}

class PosePerson {
  const PosePerson({
    required this.index,
    required this.score,
    required this.box,
    required this.keypoints,
    required this.hands,
  });

  final int index;
  final double score;
  final Rect box;
  final List<PoseKeypoint> keypoints;
  final List<HandRegion> hands;

  PoseKeypoint point(BodyKeypoint type) => keypoints[type.index];

  PosePerson copyWith({List<HandRegion>? hands}) {
    return PosePerson(
      index: index,
      score: score,
      box: box,
      keypoints: keypoints,
      hands: hands ?? this.hands,
    );
  }
}

class PoseFrameResult {
  const PoseFrameResult({
    required this.detectorName,
    required this.modelVersion,
    required this.frameIndex,
    required this.frameWidth,
    required this.frameHeight,
    required this.scaleDivisor,
    required this.inputWidth,
    required this.inputHeight,
    required this.landmarksPerPerson,
    required this.maxPeople,
    required this.people,
    required this.inferenceMicros,
    this.handDetectorName = 'none',
    this.handModelVersion = '',
    this.handLandmarksPerHand = 0,
    this.handDetections = 0,
    this.handInferenceMicros = 0,
  });

  final String detectorName;
  final String modelVersion;
  final int frameIndex;
  final int frameWidth;
  final int frameHeight;
  final int scaleDivisor;
  final int inputWidth;
  final int inputHeight;
  final int landmarksPerPerson;
  final int maxPeople;
  final List<PosePerson> people;
  final int inferenceMicros;
  final String handDetectorName;
  final String handModelVersion;
  final int handLandmarksPerHand;
  final int handDetections;
  final int handInferenceMicros;

  double get inferenceMillis => inferenceMicros / 1000.0;
  double get handInferenceMillis => handInferenceMicros / 1000.0;

  PoseFrameResult copyWith({
    List<PosePerson>? people,
    String? handDetectorName,
    String? handModelVersion,
    int? handLandmarksPerHand,
    int? handDetections,
    int? handInferenceMicros,
  }) {
    return PoseFrameResult(
      detectorName: detectorName,
      modelVersion: modelVersion,
      frameIndex: frameIndex,
      frameWidth: frameWidth,
      frameHeight: frameHeight,
      scaleDivisor: scaleDivisor,
      inputWidth: inputWidth,
      inputHeight: inputHeight,
      landmarksPerPerson: landmarksPerPerson,
      maxPeople: maxPeople,
      people: people ?? this.people,
      inferenceMicros: inferenceMicros,
      handDetectorName: handDetectorName ?? this.handDetectorName,
      handModelVersion: handModelVersion ?? this.handModelVersion,
      handLandmarksPerHand: handLandmarksPerHand ?? this.handLandmarksPerHand,
      handDetections: handDetections ?? this.handDetections,
      handInferenceMicros: handInferenceMicros ?? this.handInferenceMicros,
    );
  }
}

class MoveNetMultiPoseDetector {
  MoveNetMultiPoseDetector({this.minPersonScore = 0.18, this.threads = 2});

  final double minPersonScore;
  final int threads;

  _MoveNetWorker? _worker;
  int _frameIndex = 0;

  Future<void> initialize() async {
    if (_worker != null) {
      return;
    }

    final ByteData modelData = await rootBundle.load(
      moveNetMultiPoseModelAsset,
    );
    final Uint8List modelBytes = modelData.buffer.asUint8List(
      modelData.offsetInBytes,
      modelData.lengthInBytes,
    );
    _worker = await _MoveNetWorker.start(
      modelBytes: modelBytes,
      threads: threads,
    );
  }

  Future<PoseFrameResult> processRgb({
    required int rgbAddress,
    required int rgbLength,
    required int width,
    required int height,
    required int scaleDivisor,
    required int timestampMicros,
    int maxPeople = 6,
  }) async {
    final _MoveNetWorker? worker = _worker;
    if (worker == null) {
      throw StateError('MoveNetMultiPoseDetector is not initialized');
    }
    if (width <= 0 || height <= 0 || rgbLength < width * height * 3) {
      throw ArgumentError('Invalid RGB sample dimensions');
    }
    if (rgbAddress == 0) {
      throw ArgumentError('Invalid RGB sample pointer');
    }

    final int cappedMaxPeople = maxPeople.clamp(1, 6).toInt();
    final Stopwatch stopwatch = Stopwatch()..start();
    final _MoveNetWorkerResult workerResult = await worker.run(
      rgbAddress: rgbAddress,
      rgbLength: rgbLength,
      width: width,
      height: height,
    );
    stopwatch.stop();
    _frameIndex += 1;
    final int inferenceMicros = workerResult.inferenceMicros;

    return PoseFrameResult(
      detectorName: 'MoveNet MultiPose Lightning',
      modelVersion: 'movenet_multipose_lightning_tflite_float16_1',
      frameIndex: _frameIndex,
      frameWidth: width,
      frameHeight: height,
      scaleDivisor: scaleDivisor,
      inputWidth: width,
      inputHeight: height,
      landmarksPerPerson: 17,
      maxPeople: cappedMaxPeople,
      people: _reindexPeople(
        _mergePeople(_parsePeople(workerResult.people), cappedMaxPeople),
      ),
      inferenceMicros: inferenceMicros > 0
          ? inferenceMicros
          : stopwatch.elapsedMicroseconds,
    );
  }

  void reset() {
    _frameIndex = 0;
  }

  Future<void> close() async {
    await _worker?.close();
    _worker = null;
  }

  List<PosePerson> _parsePeople(List<List<double>> modelPeople) {
    final List<PosePerson> people = <PosePerson>[];
    for (int i = 0; i < modelPeople.length; i += 1) {
      final List<double> row = modelPeople[i];
      if (row.length < 56) {
        continue;
      }

      final double score = row[55].clamp(0.0, 1.0);
      if (score < minPersonScore) {
        continue;
      }

      final List<PoseKeypoint> keypoints = <PoseKeypoint>[
        for (int k = 0; k < BodyKeypoint.values.length; k += 1)
          PoseKeypoint(
            type: BodyKeypoint.values[k],
            y: row[k * 3].clamp(0.0, 1.0),
            x: row[k * 3 + 1].clamp(0.0, 1.0),
            score: row[k * 3 + 2].clamp(0.0, 1.0),
          ),
      ];

      final Rect rawBox = Rect.fromLTRB(
        row[52].clamp(0.0, 1.0),
        row[51].clamp(0.0, 1.0),
        row[54].clamp(0.0, 1.0),
        row[53].clamp(0.0, 1.0),
      );

      people.add(
        PosePerson(
          index: i,
          score: score,
          box: _validBox(rawBox, keypoints),
          keypoints: keypoints,
          hands: <HandRegion>[
            if (_handRegion(keypoints, isLeft: true) case final HandRegion hand)
              hand,
            if (_handRegion(keypoints, isLeft: false)
                case final HandRegion hand)
              hand,
          ],
        ),
      );
    }

    people.sort((PosePerson a, PosePerson b) => b.score.compareTo(a.score));
    return people;
  }

  List<PosePerson> _mergePeople(List<PosePerson> candidates, int maxPeople) {
    candidates.sort((PosePerson a, PosePerson b) => b.score.compareTo(a.score));
    final List<PosePerson> kept = <PosePerson>[];
    for (final PosePerson candidate in candidates) {
      bool duplicate = false;
      for (final PosePerson existing in kept) {
        if (_personOverlap(candidate, existing) > 0.32) {
          duplicate = true;
          break;
        }
      }
      if (duplicate) {
        continue;
      }
      kept.add(candidate);
      if (kept.length >= maxPeople) {
        break;
      }
    }
    return kept;
  }

  List<PosePerson> _reindexPeople(List<PosePerson> people) {
    return <PosePerson>[
      for (int i = 0; i < people.length; i += 1)
        PosePerson(
          index: i,
          score: people[i].score,
          box: people[i].box,
          keypoints: people[i].keypoints,
          hands: people[i].hands,
        ),
    ];
  }

  double _personOverlap(PosePerson a, PosePerson b) {
    final Rect aBox = a.box;
    final Rect bBox = b.box;
    if (aBox == Rect.zero || bBox == Rect.zero) {
      final Offset aCenter = _personCenter(a);
      final Offset bCenter = _personCenter(b);
      final double dx = aCenter.dx - bCenter.dx;
      final double dy = aCenter.dy - bCenter.dy;
      return math.sqrt(dx * dx + dy * dy) < 0.08 ? 1.0 : 0.0;
    }

    final Rect intersection = aBox.intersect(bBox);
    if (intersection.isEmpty) {
      return 0.0;
    }
    final double intersectionArea = intersection.width * intersection.height;
    final double unionArea =
        aBox.width * aBox.height + bBox.width * bBox.height - intersectionArea;
    if (unionArea <= 0.0) {
      return 0.0;
    }
    return intersectionArea / unionArea;
  }

  Offset _personCenter(PosePerson person) {
    if (person.box != Rect.zero) {
      return person.box.center;
    }
    double sumX = 0.0;
    double sumY = 0.0;
    int count = 0;
    for (final PoseKeypoint point in person.keypoints) {
      if (!point.isVisible) {
        continue;
      }
      sumX += point.x;
      sumY += point.y;
      count += 1;
    }
    if (count == 0) {
      return Offset.zero;
    }
    return Offset(sumX / count, sumY / count);
  }

  Rect _validBox(Rect modelBox, List<PoseKeypoint> keypoints) {
    if (modelBox.width > 0.01 && modelBox.height > 0.01) {
      return modelBox;
    }

    double left = 1.0;
    double top = 1.0;
    double right = 0.0;
    double bottom = 0.0;
    for (final PoseKeypoint point in keypoints) {
      if (!point.isVisible) {
        continue;
      }
      left = math.min(left, point.x);
      top = math.min(top, point.y);
      right = math.max(right, point.x);
      bottom = math.max(bottom, point.y);
    }
    if (right <= left || bottom <= top) {
      return Rect.zero;
    }
    return Rect.fromLTRB(left, top, right, bottom).inflate(0.04);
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

class _MoveNetWorker {
  _MoveNetWorker._(this._isolate, this._receivePort) {
    _subscription = _receivePort.listen(_handleMessage);
  }

  final Isolate _isolate;
  final ReceivePort _receivePort;
  final Completer<SendPort> _ready = Completer<SendPort>();
  final Completer<void> _closedCompleter = Completer<void>();
  final Map<int, Completer<_MoveNetWorkerResult>> _pending =
      <int, Completer<_MoveNetWorkerResult>>{};

  late final StreamSubscription<dynamic> _subscription;
  SendPort? _sendPort;
  bool _closed = false;
  int _nextRequestId = 0;

  static Future<_MoveNetWorker> start({
    required Uint8List modelBytes,
    required int threads,
  }) async {
    final ReceivePort receivePort = ReceivePort();
    final Isolate isolate = await Isolate.spawn<_MoveNetWorkerStart>(
      _workerMain,
      _MoveNetWorkerStart(
        sendPort: receivePort.sendPort,
        modelData: TransferableTypedData.fromList(<TypedData>[modelBytes]),
        threads: threads,
      ),
      debugName: 'MoveNetMultiPoseWorker',
    );
    final _MoveNetWorker worker = _MoveNetWorker._(isolate, receivePort);
    try {
      worker._sendPort = await worker._ready.future;
      return worker;
    } on Object {
      isolate.kill(priority: Isolate.immediate);
      await worker._subscription.cancel();
      receivePort.close();
      rethrow;
    }
  }

  Future<_MoveNetWorkerResult> run({
    required int rgbAddress,
    required int rgbLength,
    required int width,
    required int height,
  }) {
    if (_closed) {
      throw StateError('MoveNet worker is closed');
    }

    final SendPort? sendPort = _sendPort;
    if (sendPort == null) {
      throw StateError('MoveNet worker is not ready');
    }

    final int requestId = _nextRequestId++;
    final Completer<_MoveNetWorkerResult> completer =
        Completer<_MoveNetWorkerResult>();
    _pending[requestId] = completer;
    sendPort.send(
      _MoveNetWorkerRun(
        id: requestId,
        rgbAddress: rgbAddress,
        rgbLength: rgbLength,
        width: width,
        height: height,
      ),
    );
    return completer.future;
  }

  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    _sendPort?.send(const _MoveNetWorkerClose());
    for (final Completer<_MoveNetWorkerResult> completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('MoveNet worker closed'));
      }
    }
    _pending.clear();
    try {
      await _closedCompleter.future.timeout(const Duration(seconds: 2));
    } on Object {
      _isolate.kill(priority: Isolate.immediate);
    }
    await _subscription.cancel();
    _receivePort.close();
  }

  void _handleMessage(dynamic message) {
    if (message is _MoveNetWorkerReady) {
      if (!_ready.isCompleted) {
        _ready.complete(message.sendPort);
      }
      return;
    }

    if (message is _MoveNetWorkerResult) {
      final Completer<_MoveNetWorkerResult>? completer = _pending.remove(
        message.id,
      );
      if (completer != null && !completer.isCompleted) {
        completer.complete(message);
      }
      return;
    }

    if (message is _MoveNetWorkerError) {
      final StateError error = StateError(message.message);
      if (message.id == null) {
        if (!_ready.isCompleted) {
          _ready.completeError(error);
        }
      } else {
        final Completer<_MoveNetWorkerResult>? completer = _pending.remove(
          message.id,
        );
        if (completer != null && !completer.isCompleted) {
          completer.completeError(error);
        }
      }
      return;
    }

    if (message is _MoveNetWorkerClosed) {
      if (!_closedCompleter.isCompleted) {
        _closedCompleter.complete();
      }
    }
  }
}

class _MoveNetWorkerStart {
  const _MoveNetWorkerStart({
    required this.sendPort,
    required this.modelData,
    required this.threads,
  });

  final SendPort sendPort;
  final TransferableTypedData modelData;
  final int threads;
}

class _MoveNetWorkerReady {
  const _MoveNetWorkerReady(this.sendPort);

  final SendPort sendPort;
}

class _MoveNetWorkerRun {
  const _MoveNetWorkerRun({
    required this.id,
    required this.rgbAddress,
    required this.rgbLength,
    required this.width,
    required this.height,
  });

  final int id;
  final int rgbAddress;
  final int rgbLength;
  final int width;
  final int height;
}

class _MoveNetWorkerResult {
  const _MoveNetWorkerResult({
    required this.id,
    required this.people,
    required this.inferenceMicros,
  });

  final int id;
  final List<List<double>> people;
  final int inferenceMicros;
}

class _MoveNetWorkerError {
  const _MoveNetWorkerError({
    required this.id,
    required this.message,
    required this.stack,
  });

  final int? id;
  final String message;
  final String stack;
}

class _MoveNetWorkerClose {
  const _MoveNetWorkerClose();
}

class _MoveNetWorkerClosed {
  const _MoveNetWorkerClosed();
}

Future<void> _workerMain(_MoveNetWorkerStart start) async {
  final ReceivePort commandPort = ReceivePort();
  Interpreter? interpreter;
  List<int>? inputShape;

  try {
    final Uint8List modelBytes = start.modelData.materialize().asUint8List();
    final InterpreterOptions options = InterpreterOptions()
      ..threads = start.threads;
    try {
      interpreter = Interpreter.fromBuffer(modelBytes, options: options);
    } finally {
      options.delete();
    }
    start.sendPort.send(_MoveNetWorkerReady(commandPort.sendPort));
  } on Object catch (error, stackTrace) {
    start.sendPort.send(
      _MoveNetWorkerError(
        id: null,
        message: error.toString(),
        stack: stackTrace.toString(),
      ),
    );
    commandPort.close();
    return;
  }

  await for (final dynamic message in commandPort) {
    if (message is _MoveNetWorkerClose) {
      break;
    }

    if (message is! _MoveNetWorkerRun) {
      continue;
    }

    try {
      final ffi.Pointer<ffi.Uint8> rgbPointer =
          ffi.Pointer<ffi.Uint8>.fromAddress(message.rgbAddress);
      final Uint8List rgb = rgbPointer.asTypedList(message.rgbLength);
      final List<int> requestedShape = <int>[
        1,
        message.height,
        message.width,
        3,
      ];
      if (!_sameIntList(inputShape, requestedShape)) {
        interpreter.resizeInputTensor(0, requestedShape);
        interpreter.allocateTensors();
        inputShape = requestedShape;
      }

      final List<List<List<double>>> output = <List<List<double>>>[
        List<List<double>>.generate(
          6,
          (_) => List<double>.filled(56, 0.0),
          growable: false,
        ),
      ];

      final Stopwatch stopwatch = Stopwatch()..start();
      interpreter.run(rgb, output);
      stopwatch.stop();
      final int nativeInferenceMicros =
          interpreter.lastNativeInferenceDurationMicroSeconds;
      start.sendPort.send(
        _MoveNetWorkerResult(
          id: message.id,
          people: output.first,
          inferenceMicros: nativeInferenceMicros > 0
              ? nativeInferenceMicros
              : stopwatch.elapsedMicroseconds,
        ),
      );
    } on Object catch (error, stackTrace) {
      start.sendPort.send(
        _MoveNetWorkerError(
          id: message.id,
          message: error.toString(),
          stack: stackTrace.toString(),
        ),
      );
    }
  }

  commandPort.close();
  interpreter.close();
  start.sendPort.send(const _MoveNetWorkerClosed());
}

bool _sameIntList(List<int>? a, List<int> b) {
  if (a == null || a.length != b.length) {
    return false;
  }
  for (int i = 0; i < a.length; i += 1) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}
