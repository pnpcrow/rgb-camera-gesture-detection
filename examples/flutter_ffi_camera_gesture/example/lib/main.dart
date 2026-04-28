import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart' as camera;
import 'package:camera_macos/camera_macos.dart' as camera_macos;
import 'package:ffi/ffi.dart' as package_ffi;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as image_lib;

import 'hand_landmark_detector.dart';
import 'movenet_multipose.dart';
import 'pose_detection_blazepose.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GestureCameraApp());
}

enum SampleScale {
  quarter(4, 256, '1/4', 'fast 256px pose input', false),
  half(2, 512, '1/2', 'single-pass 512px pose input', false),
  hand(2, 512, 'Hand', 'single-pass 512px + wrist ROI detail', true);

  const SampleScale(
    this.divisor,
    this.maxInputSide,
    this.label,
    this.description,
    this.refineHands,
  );

  final int divisor;
  final int maxInputSide;
  final String label;
  final String description;
  final bool refineHands;
}

enum PoseBackend {
  moveNet('MoveNet', 'single-pass 17-keypoint MultiPose, cap 6', false),
  poseDetection(
    'PoseDetect',
    'YOLOv8n + BlazePose lite, 33 landmarks, cap 10',
    true,
  );

  const PoseBackend(this.label, this.description, this.prefersBgr);

  final String label;
  final String description;
  final bool prefersBgr;
}

enum _SampleColorOrder { rgb, bgr }

const int _maxHandRoisPerFrame = 4;
const int _handCropSize = 224;
const double _handRoiExpansion = 1.60;

class GestureCameraApp extends StatelessWidget {
  const GestureCameraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const GestureCameraPage(),
    );
  }
}

class GestureCameraPage extends StatefulWidget {
  const GestureCameraPage({super.key});

  @override
  State<GestureCameraPage> createState() => _GestureCameraPageState();
}

class _GestureCameraPageState extends State<GestureCameraPage> {
  final MoveNetMultiPoseDetector _moveNetDetector = MoveNetMultiPoseDetector();
  final PoseDetectionBlazePoseDetector _poseDetectionDetector =
      PoseDetectionBlazePoseDetector();
  final HandLandmarkDetector _handLandmarkDetector = HandLandmarkDetector();
  final _HandGestureRefiner _handRefiner = _HandGestureRefiner();
  final _PerfStats _perfStats = _PerfStats(maxSamples: 120);
  final Stopwatch _uptime = Stopwatch()..start();

  List<_CameraChoice> _cameras = <_CameraChoice>[];
  camera.CameraController? _windowsController;
  camera_macos.CameraMacOSController? _macController;
  int? _selectedCameraIndex;
  int _cameraViewVersion = 0;
  PoseBackend _backend = PoseBackend.moveNet;
  SampleScale _scale = SampleScale.quarter;
  PoseFrameResult? _poseResult;
  Timer? _snapshotTimer;

  String _status = 'Loading cameras';
  String _sampleSource = 'none';
  String _detectorStatus = 'Loading MoveNet MultiPose';
  DateTime _lastSampleAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _processing = false;
  bool _moveNetReady = false;
  bool _poseDetectionReady = false;
  bool _handInferenceEnabled = false;
  bool _handDetectorReady = false;
  bool _moveNetInitializing = false;
  bool _poseDetectionInitializing = false;
  bool _handDetectorInitializing = false;
  bool _snapshotBusy = false;
  int _processedFrames = 0;
  int _droppedFrames = 0;
  int _cameraFrames = 0;
  String _handDetectorStatus = 'HandNet off';

  bool get _usesMacCamera => Platform.isMacOS;

  bool get _activeDetectorReady {
    return switch (_backend) {
      PoseBackend.moveNet => _moveNetReady,
      PoseBackend.poseDetection => _poseDetectionReady,
    };
  }

  _SampleColorOrder get _sampleColorOrder {
    return _backend.prefersBgr ? _SampleColorOrder.bgr : _SampleColorOrder.rgb;
  }

  Duration get _sampleInterval {
    return switch (_scale) {
      SampleScale.quarter => const Duration(milliseconds: 100),
      SampleScale.half => const Duration(milliseconds: 125),
      SampleScale.hand => const Duration(milliseconds: 125),
    };
  }

  @override
  void initState() {
    super.initState();
    unawaited(_initializeMoveNetDetector());
    unawaited(_loadCameras());
  }

  Future<void> _initializeMoveNetDetector() async {
    if (_moveNetReady || _moveNetInitializing) {
      return;
    }
    _moveNetInitializing = true;
    try {
      await _moveNetDetector.initialize();
      if (!mounted) {
        return;
      }
      setState(() {
        _moveNetReady = true;
        _detectorStatus = 'MoveNet MultiPose worker ready';
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _moveNetReady = false;
        _detectorStatus = 'MoveNet init failed: $error';
      });
    } finally {
      _moveNetInitializing = false;
    }
  }

  Future<void> _initializePoseDetectionDetector() async {
    if (_poseDetectionReady || _poseDetectionInitializing) {
      return;
    }
    _poseDetectionInitializing = true;
    try {
      if (mounted) {
        setState(() {
          _detectorStatus = 'Loading pose_detection BlazePose';
        });
      }
      await _poseDetectionDetector.initialize();
      if (!mounted) {
        return;
      }
      setState(() {
        _poseDetectionReady = true;
        _detectorStatus = 'pose_detection BlazePose ready';
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _poseDetectionReady = false;
        _detectorStatus = 'pose_detection init failed: $error';
      });
    } finally {
      _poseDetectionInitializing = false;
    }
  }

  Future<void> _ensureBackendInitialized(PoseBackend backend) {
    return switch (backend) {
      PoseBackend.moveNet => _initializeMoveNetDetector(),
      PoseBackend.poseDetection => _initializePoseDetectionDetector(),
    };
  }

  Future<void> _initializeHandLandmarkDetector() async {
    if (_handDetectorReady || _handDetectorInitializing) {
      return;
    }
    _handDetectorInitializing = true;
    try {
      if (mounted) {
        setState(() {
          _handDetectorStatus = 'Loading hand_detection landmarks';
        });
      }
      await _handLandmarkDetector.initialize();
      if (!mounted) {
        return;
      }
      setState(() {
        _handDetectorReady = true;
        _handDetectorStatus = 'hand_detection ready';
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _handDetectorReady = false;
        _handDetectorStatus = 'hand_detection init failed: $error';
      });
    } finally {
      _handDetectorInitializing = false;
    }
  }

  @override
  void dispose() {
    _snapshotTimer?.cancel();
    final camera.CameraController? windowsController = _windowsController;
    if (windowsController != null) {
      unawaited(_stopWindowsController(windowsController));
    }
    final camera_macos.CameraMacOSController? macController = _macController;
    if (macController != null) {
      unawaited(_stopMacController(macController));
    }
    unawaited(_moveNetDetector.close());
    unawaited(_poseDetectionDetector.close());
    unawaited(_handLandmarkDetector.close());
    super.dispose();
  }

  Future<void> _loadCameras() async {
    try {
      final List<_CameraChoice> cameras = _usesMacCamera
          ? await _loadMacCameras()
          : await _loadCameraPackageCameras();
      if (!mounted) {
        return;
      }
      setState(() {
        _cameras = cameras;
        _status = cameras.isEmpty ? 'No cameras found' : 'Select a camera';
      });
      if (cameras.isNotEmpty) {
        await _selectCamera(0);
      }
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _status = 'Camera discovery failed: $error';
      });
    }
  }

  Future<List<_CameraChoice>> _loadMacCameras() async {
    final List<camera_macos.CameraMacOSDevice> devices = await camera_macos
        .CameraMacOS
        .instance
        .listDevices(deviceType: camera_macos.CameraMacOSDeviceType.video);
    return <_CameraChoice>[
      for (final camera_macos.CameraMacOSDevice device in devices)
        _CameraChoice(
          id: device.deviceId,
          name: device.localizedName?.isNotEmpty == true
              ? device.localizedName!
              : device.deviceId,
          macDevice: device,
        ),
    ];
  }

  Future<List<_CameraChoice>> _loadCameraPackageCameras() async {
    final List<camera.CameraDescription> descriptions = await camera
        .availableCameras();
    return <_CameraChoice>[
      for (final camera.CameraDescription description in descriptions)
        _CameraChoice(
          id: description.name,
          name: description.name,
          cameraDescription: description,
        ),
    ];
  }

  Future<void> _selectCamera(int index) async {
    if (index < 0 || index >= _cameras.length) {
      return;
    }

    setState(() {
      _selectedCameraIndex = index;
      _status = 'Opening ${_cameras[index].name}';
      _poseResult = null;
      _processedFrames = 0;
      _droppedFrames = 0;
      _cameraFrames = 0;
      _perfStats.reset();
    });

    _resetActiveDetector();
    _snapshotTimer?.cancel();
    _snapshotTimer = null;

    final camera.CameraController? previousWindowsController =
        _windowsController;
    if (previousWindowsController != null) {
      await _stopWindowsController(previousWindowsController);
      _windowsController = null;
    }

    final camera_macos.CameraMacOSController? previousMacController =
        _macController;
    if (previousMacController != null) {
      await _stopMacController(previousMacController);
      _macController = null;
    }

    if (_usesMacCamera) {
      setState(() {
        _cameraViewVersion += 1;
        _status = 'Opening macOS camera view';
      });
      return;
    }

    await _openCameraPackageController(_cameras[index]);
  }

  Future<void> _openCameraPackageController(_CameraChoice choice) async {
    final camera.CameraDescription? description = choice.cameraDescription;
    if (description == null) {
      return;
    }

    final camera.CameraController controller = camera.CameraController(
      description,
      camera.ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: camera.ImageFormatGroup.yuv420,
    );

    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _windowsController = controller;
        _status = 'Camera ready';
      });
      await _startCameraPackageSampling(controller);
    } on Object catch (error) {
      await controller.dispose();
      if (!mounted) {
        return;
      }
      setState(() {
        _windowsController = null;
        _status = 'Camera open failed: $error';
      });
    }
  }

  Future<void> _stopWindowsController(
    camera.CameraController controller,
  ) async {
    _snapshotTimer?.cancel();
    _snapshotTimer = null;
    try {
      if (controller.value.isInitialized &&
          controller.value.isStreamingImages &&
          controller.supportsImageStreaming()) {
        await controller.stopImageStream();
      }
    } on Object {
      // The controller may already be tearing down.
    }
    await controller.dispose();
  }

  Future<void> _stopMacController(
    camera_macos.CameraMacOSController controller,
  ) async {
    try {
      if (controller.isStreamingImageData) {
        await controller.stopImageStream();
      }
    } on Object {
      // The controller may already be tearing down.
    }
    try {
      await controller.destroy();
    } on Object {
      // The native view may already own destruction.
    }
  }

  Future<void> _startCameraPackageSampling(
    camera.CameraController controller,
  ) async {
    if (!controller.supportsImageStreaming()) {
      _startSnapshotFallback(controller, 'image stream unsupported');
      return;
    }

    try {
      await controller.startImageStream(_onCameraPackageImage);
      if (!mounted) {
        return;
      }
      setState(() {
        _sampleSource = 'camera image stream';
        _status = 'Streaming frames to FFI detector';
      });
    } on Object catch (error) {
      _startSnapshotFallback(controller, 'stream fallback: $error');
    }
  }

  Future<void> _onMacCameraInitialized(
    camera_macos.CameraMacOSController controller,
  ) async {
    _macController = controller;
    if (mounted) {
      setState(() {
        _status = 'macOS camera ready';
      });
    }

    try {
      await controller.startImageStream(_onMacImageData);
      if (!mounted) {
        return;
      }
      setState(() {
        _sampleSource = 'macOS argb stream';
        _status = 'Streaming macOS frames to FFI detector';
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _status = 'macOS image stream failed: $error';
      });
    }
  }

  void _startSnapshotFallback(
    camera.CameraController controller,
    String reason,
  ) {
    _snapshotTimer?.cancel();
    _snapshotTimer = Timer.periodic(const Duration(milliseconds: 350), (_) {
      unawaited(_sampleSnapshot(controller));
    });
    if (!mounted) {
      return;
    }
    setState(() {
      _sampleSource = 'snapshot fallback';
      _status = '$reason; using low-rate snapshots';
    });
  }

  void _onCameraPackageImage(camera.CameraImage image) {
    _cameraFrames += 1;
    if (!_shouldSample()) {
      return;
    }

    final Stopwatch preprocessWatch = Stopwatch()..start();
    final _RgbSample? sample = _sampleCameraPackageImage(
      image,
      _scale,
      _sampleColorOrder,
    );
    preprocessWatch.stop();
    if (sample == null) {
      _droppedFrames += 1;
      return;
    }
    unawaited(
      _processSample(
        sample,
        'stream ${image.format.group.name}',
        preprocessMicros: preprocessWatch.elapsedMicroseconds,
      ),
    );
  }

  void _onMacImageData(camera_macos.CameraImageData? image) {
    if (image == null) {
      return;
    }
    _cameraFrames += 1;
    if (!_shouldSample()) {
      return;
    }

    final Stopwatch preprocessWatch = Stopwatch()..start();
    final _RgbSample sample = _sampleMacImageData(
      image,
      _scale,
      _sampleColorOrder,
    );
    preprocessWatch.stop();
    unawaited(
      _processSample(
        sample,
        'macOS argb8888 stream',
        preprocessMicros: preprocessWatch.elapsedMicroseconds,
      ),
    );
  }

  Future<void> _sampleSnapshot(camera.CameraController controller) async {
    if (_snapshotBusy || !controller.value.isInitialized || !_shouldSample()) {
      return;
    }

    _snapshotBusy = true;
    camera.XFile? file;
    try {
      file = await controller.takePicture();
      final Stopwatch preprocessWatch = Stopwatch()..start();
      final Uint8List bytes = await file.readAsBytes();
      final image_lib.Image? decoded = image_lib.decodeImage(bytes);
      if (decoded == null) {
        preprocessWatch.stop();
        _droppedFrames += 1;
        return;
      }
      final _RgbSample sample = _sampleDecodedImage(
        decoded,
        _scale,
        _sampleColorOrder,
      );
      preprocessWatch.stop();
      unawaited(
        _processSample(
          sample,
          'snapshot jpeg',
          preprocessMicros: preprocessWatch.elapsedMicroseconds,
        ),
      );
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _status = 'Snapshot sampling failed: $error';
        });
      }
    } finally {
      _snapshotBusy = false;
      final String? path = file?.path;
      if (path != null && path.isNotEmpty) {
        unawaited(File(path).delete().catchError((_) => File(path)));
      }
    }
  }

  bool _shouldSample() {
    if (_processing) {
      _droppedFrames += 1;
      return false;
    }
    final DateTime now = DateTime.now();
    if (now.difference(_lastSampleAt) < _sampleInterval) {
      return false;
    }
    _lastSampleAt = now;
    return true;
  }

  Future<void> _processSample(
    _RgbSample sample,
    String source, {
    required int preprocessMicros,
  }) async {
    final PoseBackend backend = _backend;
    final bool handEnabled = _handInferenceEnabled;
    if (!_activeDetectorReady) {
      _droppedFrames += 1;
      sample.dispose();
      unawaited(_ensureBackendInitialized(backend));
      return;
    }

    _processing = true;
    try {
      final Stopwatch totalWatch = Stopwatch()..start();
      final PoseFrameResult poseResult = switch (backend) {
        PoseBackend.moveNet => await _moveNetDetector.processRgb(
          rgbAddress: sample.address,
          rgbLength: sample.byteLength,
          width: sample.width,
          height: sample.height,
          scaleDivisor: sample.scaleDivisor,
          timestampMicros: _uptime.elapsedMicroseconds,
          maxPeople: 6,
        ),
        PoseBackend.poseDetection => await _poseDetectionDetector.processBgr(
          bgr: sample.rgb,
          width: sample.width,
          height: sample.height,
          scaleDivisor: sample.scaleDivisor,
          timestampMicros: _uptime.elapsedMicroseconds,
        ),
      };
      PoseFrameResult result =
          backend == PoseBackend.moveNet && _scale.refineHands
          ? _handRefiner.refine(sample, poseResult)
          : poseResult;
      if (handEnabled) {
        result = await _applyHandLandmarkDetection(sample, result);
      }
      totalWatch.stop();
      _perfStats.add(
        preprocessMicros: preprocessMicros,
        inferenceMicros: result.inferenceMicros,
        handInferenceMicros: result.handInferenceMicros,
        totalMicros: preprocessMicros + totalWatch.elapsedMicroseconds,
      );
      _processedFrames += 1;
      if (!mounted ||
          backend != _backend ||
          handEnabled != _handInferenceEnabled) {
        return;
      }
      setState(() {
        _poseResult = result;
        _sampleSource = source;
      });
    } on Object catch (error) {
      _droppedFrames += 1;
      if (!mounted) {
        return;
      }
      setState(() {
        _status = 'Pose detector failed: $error';
      });
    } finally {
      _processing = false;
      sample.dispose();
    }
  }

  Future<PoseFrameResult> _applyHandLandmarkDetection(
    _RgbSample sample,
    PoseFrameResult frame,
  ) async {
    if (frame.people.isEmpty) {
      return frame.copyWith(
        handDetectorName: _handLandmarkDetector.detectorName,
        handModelVersion: _handLandmarkDetector.modelVersion,
        handLandmarksPerHand: 21,
        handDetections: 0,
        handInferenceMicros: 0,
      );
    }
    if (!_handDetectorReady) {
      unawaited(_initializeHandLandmarkDetector());
      return frame.copyWith(
        handDetectorName: 'hand_detection loading',
        handModelVersion: _handLandmarkDetector.modelVersion,
        handLandmarksPerHand: 21,
        handDetections: 0,
        handInferenceMicros: 0,
      );
    }

    final List<_HandRoiCandidate> candidates = _handRoiCandidates(frame);
    if (candidates.isEmpty) {
      return frame.copyWith(
        handDetectorName: _handLandmarkDetector.detectorName,
        handModelVersion: _handLandmarkDetector.modelVersion,
        handLandmarksPerHand: 21,
        handDetections: 0,
        handInferenceMicros: 0,
      );
    }

    final Stopwatch stopwatch = Stopwatch()..start();
    final Map<String, HandLandmarkDetection> refinements =
        <String, HandLandmarkDetection>{};
    int detections = 0;

    try {
      for (final _HandRoiCandidate candidate in candidates) {
        final _HandCrop? crop = _cropHandBgr(sample, candidate.hand.roi);
        if (crop == null) {
          continue;
        }
        final HandLandmarkCropResult result = await _handLandmarkDetector
            .processBgrCrop(
              bgr: crop.bgr,
              width: crop.width,
              height: crop.height,
              sourceRoi: crop.sourceRoi,
            );
        final HandLandmarkDetection? detection = result.detection;
        if (detection == null) {
          continue;
        }
        detections += 1;
        refinements[candidate.key] = detection;
      }
    } on Object catch (error) {
      stopwatch.stop();
      if (mounted) {
        setState(() {
          _handDetectorStatus = 'hand_detection failed: $error';
        });
      }
      return frame.copyWith(
        handDetectorName: _handLandmarkDetector.detectorName,
        handModelVersion: _handLandmarkDetector.modelVersion,
        handLandmarksPerHand: 21,
        handDetections: detections,
        handInferenceMicros: stopwatch.elapsedMicroseconds,
      );
    }

    stopwatch.stop();
    return frame.copyWith(
      people: <PosePerson>[
        for (
          int personIndex = 0;
          personIndex < frame.people.length;
          personIndex += 1
        )
          _applyHandDetectionsToPerson(
            frame.people[personIndex],
            personIndex,
            refinements,
          ),
      ],
      handDetectorName: _handLandmarkDetector.detectorName,
      handModelVersion: _handLandmarkDetector.modelVersion,
      handLandmarksPerHand: 21,
      handDetections: detections,
      handInferenceMicros: stopwatch.elapsedMicroseconds,
    );
  }

  PosePerson _applyHandDetectionsToPerson(
    PosePerson person,
    int personIndex,
    Map<String, HandLandmarkDetection> refinements,
  ) {
    return person.copyWith(
      hands: <HandRegion>[
        for (int handIndex = 0; handIndex < person.hands.length; handIndex += 1)
          _applyHandDetection(
            person.hands[handIndex],
            refinements['$personIndex:$handIndex'],
          ),
      ],
    );
  }

  HandRegion _applyHandDetection(
    HandRegion hand,
    HandLandmarkDetection? detection,
  ) {
    if (detection == null) {
      return hand;
    }
    return hand.copyWith(
      roi: detection.sourceRoi,
      confidence: math.max(hand.confidence, detection.score),
      shape: detection.shape,
      shapeConfidence: detection.shape == HandShape.unknown
          ? 0.0
          : detection.shapeConfidence,
      actionPoint: detection.actionPoint,
      detailScore: detection.score,
      landmarks: detection.landmarks,
    );
  }

  List<_HandRoiCandidate> _handRoiCandidates(PoseFrameResult frame) {
    final List<_HandRoiCandidate> candidates = <_HandRoiCandidate>[];
    for (
      int personIndex = 0;
      personIndex < frame.people.length;
      personIndex += 1
    ) {
      final PosePerson person = frame.people[personIndex];
      for (int handIndex = 0; handIndex < person.hands.length; handIndex += 1) {
        final HandRegion hand = person.hands[handIndex];
        if (hand.confidence < 0.25 || hand.roi.isEmpty) {
          continue;
        }
        candidates.add(
          _HandRoiCandidate(
            personIndex: personIndex,
            handIndex: handIndex,
            hand: hand,
          ),
        );
      }
    }
    candidates.sort(
      (_HandRoiCandidate a, _HandRoiCandidate b) =>
          b.hand.confidence.compareTo(a.hand.confidence),
    );
    if (candidates.length <= _maxHandRoisPerFrame) {
      return candidates;
    }
    return candidates.sublist(0, _maxHandRoisPerFrame);
  }

  void _changeScale(SampleScale scale) {
    if (_scale == scale) {
      return;
    }
    setState(() {
      _scale = scale;
      _poseResult = null;
      _status = 'Scale changed to ${scale.label}';
      _perfStats.reset();
    });
    _resetActiveDetector();
  }

  void _changeBackend(PoseBackend backend) {
    if (_backend == backend) {
      return;
    }
    setState(() {
      _backend = backend;
      _poseResult = null;
      _processedFrames = 0;
      _droppedFrames = 0;
      _perfStats.reset();
      _status = 'Detector changed to ${backend.label}';
    });
    _resetActiveDetector();
    unawaited(_ensureBackendInitialized(backend));
  }

  void _changeHandInferenceEnabled(bool enabled) {
    if (_handInferenceEnabled == enabled) {
      return;
    }
    setState(() {
      _handInferenceEnabled = enabled;
      _poseResult = null;
      _perfStats.reset();
      _handDetectorStatus = enabled ? 'HandNet warming up' : 'HandNet off';
      _status = enabled
          ? 'Hand landmark ROI pass enabled'
          : 'Hand landmark ROI pass disabled';
    });
    if (enabled) {
      unawaited(_initializeHandLandmarkDetector());
    }
  }

  void _resetActiveDetector() {
    switch (_backend) {
      case PoseBackend.moveNet:
        _moveNetDetector.reset();
      case PoseBackend.poseDetection:
        _poseDetectionDetector.reset();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          _buildCameraBackground(),
          CustomPaint(painter: _PoseOverlayPainter(_poseResult)),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _buildTopControls(),
                  const Spacer(),
                  _buildBottomStats(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraBackground() {
    if (_usesMacCamera) {
      return _buildMacCameraBackground();
    }
    return _buildCameraPackageBackground();
  }

  Widget _buildMacCameraBackground() {
    final int? selected = _selectedCameraIndex;
    if (selected == null || selected >= _cameras.length) {
      return Center(
        child: Text(
          _status,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18),
        ),
      );
    }

    return camera_macos.CameraMacOSView(
      key: ValueKey<String>(
        'mac-camera-${_cameras[selected].id}-$_cameraViewVersion',
      ),
      deviceId: _cameras[selected].id,
      enableAudio: false,
      fit: BoxFit.cover,
      cameraMode: camera_macos.CameraMacOSMode.photo,
      resolution: camera_macos.PictureResolution.veryHigh,
      pictureFormat: camera_macos.PictureFormat.jpg,
      onCameraInizialized: (camera_macos.CameraMacOSController controller) {
        unawaited(_onMacCameraInitialized(controller));
      },
      onCameraLoading: (Object? error) {
        return Center(
          child: Text(
            error == null ? _status : 'macOS camera loading failed: $error',
            textAlign: TextAlign.center,
          ),
        );
      },
    );
  }

  Widget _buildCameraPackageBackground() {
    final camera.CameraController? controller = _windowsController;
    if (controller == null || !controller.value.isInitialized) {
      return Center(
        child: Text(
          _status,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18),
        ),
      );
    }

    final Size previewSize = controller.value.previewSize ?? const Size(16, 9);
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: previewSize.width,
          height: previewSize.height,
          child: camera.CameraPreview(controller),
        ),
      ),
    );
  }

  Widget _buildTopControls() {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            SizedBox(
              width: 320,
              child: DropdownButtonFormField<int>(
                initialValue: _selectedCameraIndex,
                decoration: const InputDecoration(
                  labelText: 'Camera',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: <DropdownMenuItem<int>>[
                  for (int i = 0; i < _cameras.length; i += 1)
                    DropdownMenuItem<int>(
                      value: i,
                      child: Text(
                        _cameras[i].name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (int? index) {
                  if (index != null) {
                    unawaited(_selectCamera(index));
                  }
                },
              ),
            ),
            SegmentedButton<SampleScale>(
              segments: const <ButtonSegment<SampleScale>>[
                ButtonSegment<SampleScale>(
                  value: SampleScale.quarter,
                  label: Text('1/4'),
                ),
                ButtonSegment<SampleScale>(
                  value: SampleScale.half,
                  label: Text('1/2'),
                ),
                ButtonSegment<SampleScale>(
                  value: SampleScale.hand,
                  label: Text('Hand'),
                ),
              ],
              selected: <SampleScale>{_scale},
              onSelectionChanged: (Set<SampleScale> value) {
                _changeScale(value.first);
              },
            ),
            SegmentedButton<PoseBackend>(
              segments: const <ButtonSegment<PoseBackend>>[
                ButtonSegment<PoseBackend>(
                  value: PoseBackend.moveNet,
                  label: Text('MoveNet'),
                ),
                ButtonSegment<PoseBackend>(
                  value: PoseBackend.poseDetection,
                  label: Text('PoseDetect'),
                ),
              ],
              selected: <PoseBackend>{_backend},
              onSelectionChanged: (Set<PoseBackend> value) {
                _changeBackend(value.first);
              },
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Text('HandNet'),
                Switch(
                  value: _handInferenceEnabled,
                  onChanged: _changeHandInferenceEnabled,
                ),
              ],
            ),
            OutlinedButton.icon(
              onPressed: () {
                _resetActiveDetector();
                setState(() {
                  _poseResult = null;
                  _processedFrames = 0;
                  _droppedFrames = 0;
                  _status = 'Detector reset';
                  _perfStats.reset();
                });
              },
              icon: const Icon(Icons.restart_alt),
              label: const Text('Reset'),
            ),
            Text(
              '${_scale.label} ${_scale.description} | '
              '${_backend.label} ${_backend.description}',
              style: const TextStyle(fontSize: 13, color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomStats() {
    final PoseFrameResult? pose = _poseResult;
    final String detectorText = pose == null
        ? 'No detector result yet'
        : 'People: ${pose.people.length}  inference '
              '${pose.inferenceMillis.toStringAsFixed(1)}ms  input '
              '${pose.inputWidth}x${pose.inputHeight}  '
              'landmarks ${pose.landmarksPerPerson}  cap ${pose.maxPeople}';
    final String handText = pose == null
        ? 'Hands: no ROI yet'
        : 'Hands: ${_handCount(pose)} ROI  '
              'detailed ${pose.handDetections}  '
              'shapes ${_handShapeCount(pose)}  '
              'hand ${pose.handInferenceMillis.toStringAsFixed(1)}ms';

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: DefaultTextStyle(
          style: const TextStyle(fontSize: 13, color: Colors.white),
          child: Wrap(
            spacing: 18,
            runSpacing: 8,
            children: <Widget>[
              Text('Detector: ${pose?.detectorName ?? _backend.label}'),
              Text('Source: $_sampleSource'),
              Text('Processed: $_processedFrames'),
              Text('Dropped/skipped: $_droppedFrames'),
              Text('Camera callbacks: $_cameraFrames'),
              Text(detectorText),
              Text(handText),
              Text(_perfStats.summary(_sampleInterval)),
              Text(
                _detectorStatus,
                style: const TextStyle(color: Colors.white70),
              ),
              Text(
                _handDetectorStatus,
                style: const TextStyle(color: Colors.white70),
              ),
              Text(_status, style: const TextStyle(color: Colors.white70)),
            ],
          ),
        ),
      ),
    );
  }

  int _handCount(PoseFrameResult pose) {
    int count = 0;
    for (final PosePerson person in pose.people) {
      count += person.hands.length;
    }
    return count;
  }

  int _handShapeCount(PoseFrameResult pose) {
    int count = 0;
    for (final PosePerson person in pose.people) {
      for (final HandRegion hand in person.hands) {
        if (hand.shape != HandShape.unknown && hand.shapeConfidence >= 0.35) {
          count += 1;
        }
      }
    }
    return count;
  }
}

class _CameraChoice {
  const _CameraChoice({
    required this.id,
    required this.name,
    this.cameraDescription,
    this.macDevice,
  });

  final String id;
  final String name;
  final camera.CameraDescription? cameraDescription;
  final camera_macos.CameraMacOSDevice? macDevice;
}

class _RgbSample {
  _RgbSample._({
    required this.pointer,
    required this.rgb,
    required this.width,
    required this.height,
    required this.scaleDivisor,
    required this.byteLength,
    required this.colorOrder,
  });

  factory _RgbSample.allocate({
    required int width,
    required int height,
    required int scaleDivisor,
    required _SampleColorOrder colorOrder,
  }) {
    final int byteLength = width * height * 3;
    final ffi.Pointer<ffi.Uint8> pointer = package_ffi.calloc<ffi.Uint8>(
      byteLength,
    );
    return _RgbSample._(
      pointer: pointer,
      rgb: pointer.asTypedList(byteLength),
      width: width,
      height: height,
      scaleDivisor: scaleDivisor,
      byteLength: byteLength,
      colorOrder: colorOrder,
    );
  }

  final ffi.Pointer<ffi.Uint8> pointer;
  final Uint8List rgb;
  final int width;
  final int height;
  final int scaleDivisor;
  final int byteLength;
  final _SampleColorOrder colorOrder;
  bool _disposed = false;

  int get address => pointer.address;

  void dispose() {
    if (_disposed) {
      return;
    }
    package_ffi.calloc.free(pointer);
    _disposed = true;
  }
}

class _HandRoiCandidate {
  const _HandRoiCandidate({
    required this.personIndex,
    required this.handIndex,
    required this.hand,
  });

  final int personIndex;
  final int handIndex;
  final HandRegion hand;

  String get key => '$personIndex:$handIndex';
}

class _HandCrop {
  const _HandCrop({
    required this.bgr,
    required this.width,
    required this.height,
    required this.sourceRoi,
  });

  final Uint8List bgr;
  final int width;
  final int height;
  final Rect sourceRoi;
}

_HandCrop? _cropHandBgr(_RgbSample sample, Rect roi) {
  if (sample.width <= 0 || sample.height <= 0 || roi.isEmpty) {
    return null;
  }

  final Rect sourceRoi = _expandAndClampRect(roi, _handRoiExpansion);
  if (sourceRoi.width <= 0.01 || sourceRoi.height <= 0.01) {
    return null;
  }

  final Uint8List bgr = Uint8List(_handCropSize * _handCropSize * 3);
  for (int y = 0; y < _handCropSize; y += 1) {
    final double sourceY =
        sourceRoi.top + (y + 0.5) / _handCropSize * sourceRoi.height;
    final int sy = (sourceY * sample.height).floor().clamp(
      0,
      sample.height - 1,
    );
    for (int x = 0; x < _handCropSize; x += 1) {
      final double sourceX =
          sourceRoi.left + (x + 0.5) / _handCropSize * sourceRoi.width;
      final int sx = (sourceX * sample.width).floor().clamp(
        0,
        sample.width - 1,
      );
      final _Rgb rgb = _rgbFromSample(sample, sx, sy);
      final int offset = (y * _handCropSize + x) * 3;
      bgr[offset] = rgb.b;
      bgr[offset + 1] = rgb.g;
      bgr[offset + 2] = rgb.r;
    }
  }

  return _HandCrop(
    bgr: bgr,
    width: _handCropSize,
    height: _handCropSize,
    sourceRoi: sourceRoi,
  );
}

Rect _expandAndClampRect(Rect rect, double scale) {
  final Offset center = rect.center;
  final double size = math.max(rect.width, rect.height) * scale;
  final double half = size / 2.0;
  final double left = (center.dx - half).clamp(0.0, 1.0);
  final double top = (center.dy - half).clamp(0.0, 1.0);
  final double right = (center.dx + half).clamp(0.0, 1.0);
  final double bottom = (center.dy + half).clamp(0.0, 1.0);
  if (right <= left || bottom <= top) {
    return Rect.zero;
  }
  return Rect.fromLTRB(left, top, right, bottom);
}

class _HandGestureRefiner {
  PoseFrameResult refine(_RgbSample sample, PoseFrameResult frame) {
    if (frame.people.isEmpty) {
      return frame;
    }

    return frame.copyWith(
      people: <PosePerson>[
        for (final PosePerson person in frame.people)
          person.copyWith(
            hands: <HandRegion>[
              for (final HandRegion hand in person.hands)
                _refineHand(sample, person, hand),
            ],
          ),
      ],
    );
  }

  HandRegion _refineHand(
    _RgbSample sample,
    PosePerson person,
    HandRegion hand,
  ) {
    final _RoiStats? stats = _measureRoi(sample, hand.roi);
    if (stats == null || stats.activeRatio < 0.04 || stats.contrast < 8.0) {
      return hand.copyWith(
        shape: HandShape.unknown,
        shapeConfidence: 0.0,
        clearActionPoint: true,
        detailScore: 0.0,
      );
    }

    final _ShapeGuess guess = _classify(stats, hand.confidence);
    final Offset? armDirection = _armDirection(person, hand.isLeft);
    final Offset actionInRoi = guess.shape == HandShape.pointingCandidate
        ? stats.extremePoint(armDirection)
        : stats.centroid;

    return hand.copyWith(
      shape: guess.shape,
      shapeConfidence: guess.confidence,
      actionPoint: Offset(
        (hand.roi.left + actionInRoi.dx * hand.roi.width).clamp(0.0, 1.0),
        (hand.roi.top + actionInRoi.dy * hand.roi.height).clamp(0.0, 1.0),
      ),
      detailScore: stats.activeRatio,
    );
  }

  _ShapeGuess _classify(_RoiStats stats, double handConfidence) {
    HandShape shape = HandShape.unknown;
    double shapeScore = 0.0;

    if (stats.aspectRatio >= 1.75 &&
        stats.fillRatio <= 0.64 &&
        stats.activeRatio >= 0.08) {
      shape = HandShape.pointingCandidate;
      shapeScore = ((stats.aspectRatio - 1.2) / 1.6).clamp(0.0, 1.0);
    } else if (stats.fillRatio >= 0.62 &&
        stats.aspectRatio <= 1.45 &&
        stats.boxAreaRatio <= 0.58) {
      shape = HandShape.fistCandidate;
      shapeScore = ((stats.fillRatio - 0.48) / 0.34).clamp(0.0, 1.0);
    } else if ((stats.boxAreaRatio >= 0.34 && stats.fillRatio <= 0.60) ||
        (stats.activeRatio >= 0.22 && stats.aspectRatio <= 1.65)) {
      shape = HandShape.openPalmCandidate;
      shapeScore = math.max(
        ((stats.boxAreaRatio - 0.18) / 0.48).clamp(0.0, 1.0),
        ((stats.activeRatio - 0.12) / 0.28).clamp(0.0, 1.0),
      );
    }

    if (shape == HandShape.unknown) {
      return const _ShapeGuess(HandShape.unknown, 0.0);
    }

    final double contrastScore = (stats.contrast / 48.0).clamp(0.0, 1.0);
    final double confidence =
        handConfidence * (0.55 + contrastScore * 0.25 + shapeScore * 0.20);
    return _ShapeGuess(shape, confidence.clamp(0.0, 1.0));
  }

  _RoiStats? _measureRoi(_RgbSample sample, Rect roi) {
    if (sample.width <= 0 || sample.height <= 0) {
      return null;
    }

    final int left = (roi.left * sample.width).floor().clamp(
      0,
      sample.width - 1,
    );
    final int top = (roi.top * sample.height).floor().clamp(
      0,
      sample.height - 1,
    );
    final int right = (roi.right * sample.width).ceil().clamp(
      left + 1,
      sample.width,
    );
    final int bottom = (roi.bottom * sample.height).ceil().clamp(
      top + 1,
      sample.height,
    );
    final int width = right - left;
    final int height = bottom - top;
    if (width < 12 || height < 12) {
      return null;
    }

    final int border = math.max(2, math.min(width, height) ~/ 6);
    int count = 0;
    int borderCount = 0;
    double sum = 0.0;
    double sumSquared = 0.0;
    double borderSum = 0.0;

    for (int y = top; y < bottom; y += 1) {
      for (int x = left; x < right; x += 1) {
        final double luma = _luma(sample, x, y);
        sum += luma;
        sumSquared += luma * luma;
        count += 1;
        if (x - left < border ||
            right - x <= border ||
            y - top < border ||
            bottom - y <= border) {
          borderSum += luma;
          borderCount += 1;
        }
      }
    }

    if (count == 0) {
      return null;
    }

    final double mean = sum / count;
    final double variance = math.max(0.0, sumSquared / count - mean * mean);
    final double contrast = math.sqrt(variance);
    final double borderMean = borderCount > 0 ? borderSum / borderCount : mean;
    final double threshold = math.max(14.0, contrast * 0.70);

    int active = 0;
    int minX = right;
    int minY = bottom;
    int maxX = left;
    int maxY = top;
    double sumX = 0.0;
    double sumY = 0.0;

    for (int y = top; y < bottom; y += 1) {
      for (int x = left; x < right; x += 1) {
        final double luma = _luma(sample, x, y);
        if ((luma - borderMean).abs() < threshold) {
          continue;
        }
        active += 1;
        minX = math.min(minX, x);
        minY = math.min(minY, y);
        maxX = math.max(maxX, x);
        maxY = math.max(maxY, y);
        sumX += x - left;
        sumY += y - top;
      }
    }

    if (active == 0) {
      return null;
    }

    final double boxWidth = (maxX - minX + 1).toDouble();
    final double boxHeight = (maxY - minY + 1).toDouble();
    final double boxArea = boxWidth * boxHeight;
    final double roiArea = width * height.toDouble();

    return _RoiStats(
      centroid: Offset(
        (sumX / active / width).clamp(0.0, 1.0),
        (sumY / active / height).clamp(0.0, 1.0),
      ),
      minPoint: Offset(
        ((minX - left) / width).clamp(0.0, 1.0),
        ((minY - top) / height).clamp(0.0, 1.0),
      ),
      maxPoint: Offset(
        ((maxX - left) / width).clamp(0.0, 1.0),
        ((maxY - top) / height).clamp(0.0, 1.0),
      ),
      activeRatio: active / roiArea,
      fillRatio: active / boxArea,
      boxAreaRatio: boxArea / roiArea,
      aspectRatio:
          math.max(boxWidth, boxHeight) /
          math.max(1.0, math.min(boxWidth, boxHeight)),
      contrast: contrast,
    );
  }

  Offset? _armDirection(PosePerson person, bool isLeft) {
    final PoseKeypoint elbow = person.point(
      isLeft ? BodyKeypoint.leftElbow : BodyKeypoint.rightElbow,
    );
    final PoseKeypoint wrist = person.point(
      isLeft ? BodyKeypoint.leftWrist : BodyKeypoint.rightWrist,
    );
    if (elbow.score < 0.20 || wrist.score < 0.20) {
      return null;
    }
    final double dx = wrist.x - elbow.x;
    final double dy = wrist.y - elbow.y;
    final double length = math.sqrt(dx * dx + dy * dy);
    if (length <= 0.0001) {
      return null;
    }
    return Offset(dx / length, dy / length);
  }

  double _luma(_RgbSample sample, int x, int y) {
    final int offset = (y * sample.width + x) * 3;
    if (offset + 2 >= sample.rgb.length) {
      return 0.0;
    }
    final int r = sample.colorOrder == _SampleColorOrder.rgb
        ? sample.rgb[offset]
        : sample.rgb[offset + 2];
    final int g = sample.rgb[offset + 1];
    final int b = sample.colorOrder == _SampleColorOrder.rgb
        ? sample.rgb[offset + 2]
        : sample.rgb[offset];
    return r * 0.299 + g * 0.587 + b * 0.114;
  }
}

class _ShapeGuess {
  const _ShapeGuess(this.shape, this.confidence);

  final HandShape shape;
  final double confidence;
}

class _RoiStats {
  const _RoiStats({
    required this.centroid,
    required this.minPoint,
    required this.maxPoint,
    required this.activeRatio,
    required this.fillRatio,
    required this.boxAreaRatio,
    required this.aspectRatio,
    required this.contrast,
  });

  final Offset centroid;
  final Offset minPoint;
  final Offset maxPoint;
  final double activeRatio;
  final double fillRatio;
  final double boxAreaRatio;
  final double aspectRatio;
  final double contrast;

  Offset extremePoint(Offset? direction) {
    if (direction == null) {
      return centroid;
    }

    final List<Offset> corners = <Offset>[
      minPoint,
      Offset(maxPoint.dx, minPoint.dy),
      maxPoint,
      Offset(minPoint.dx, maxPoint.dy),
    ];
    Offset best = centroid;
    double bestProjection = -double.infinity;
    for (final Offset corner in corners) {
      final double projection =
          (corner.dx - 0.5) * direction.dx + (corner.dy - 0.5) * direction.dy;
      if (projection > bestProjection) {
        bestProjection = projection;
        best = corner;
      }
    }
    return best;
  }
}

class _PerfStats {
  _PerfStats({required this.maxSamples});

  final int maxSamples;
  final List<_PerfSample> _samples = <_PerfSample>[];

  void add({
    required int preprocessMicros,
    required int inferenceMicros,
    required int handInferenceMicros,
    required int totalMicros,
  }) {
    _samples.add(
      _PerfSample(
        preprocessMicros: math.max(0, preprocessMicros),
        inferenceMicros: math.max(0, inferenceMicros),
        handInferenceMicros: math.max(0, handInferenceMicros),
        totalMicros: math.max(0, totalMicros),
      ),
    );
    while (_samples.length > maxSamples) {
      _samples.removeAt(0);
    }
  }

  void reset() {
    _samples.clear();
  }

  String summary(Duration sampleInterval) {
    if (_samples.isEmpty) {
      return 'Perf: no samples yet';
    }

    final double preprocessMs = _averageMicros(
      (_PerfSample sample) => sample.preprocessMicros,
    );
    final double inferenceMs = _averageMicros(
      (_PerfSample sample) => sample.inferenceMicros,
    );
    final double handMs = _averageMicros(
      (_PerfSample sample) => sample.handInferenceMicros,
    );
    final double totalMs = _averageMicros(
      (_PerfSample sample) => sample.totalMicros,
    );
    final double p95TotalMs = _percentileMicros(
      (_PerfSample sample) => sample.totalMicros,
      0.95,
    );
    final double duty = sampleInterval.inMicroseconds <= 0
        ? 0.0
        : (_average((_PerfSample sample) => sample.totalMicros) /
                  sampleInterval.inMicroseconds *
                  100.0)
              .clamp(0.0, 999.0);

    return 'Perf: pre ${preprocessMs.toStringAsFixed(1)}ms  '
        'pose ${inferenceMs.toStringAsFixed(1)}ms  '
        'hand ${handMs.toStringAsFixed(1)}ms  '
        'total ${totalMs.toStringAsFixed(1)}ms  '
        'p95 ${p95TotalMs.toStringAsFixed(1)}ms  '
        'duty ${duty.toStringAsFixed(0)}%';
  }

  double _averageMicros(int Function(_PerfSample sample) value) {
    return _average(value) / 1000.0;
  }

  double _average(int Function(_PerfSample sample) value) {
    if (_samples.isEmpty) {
      return 0.0;
    }
    int sum = 0;
    for (final _PerfSample sample in _samples) {
      sum += value(sample);
    }
    return sum / _samples.length;
  }

  double _percentileMicros(
    int Function(_PerfSample sample) value,
    double percentile,
  ) {
    if (_samples.isEmpty) {
      return 0.0;
    }
    final List<int> values = <int>[
      for (final _PerfSample sample in _samples) value(sample),
    ]..sort();
    final int index = ((values.length - 1) * percentile)
        .ceil()
        .clamp(0, values.length - 1)
        .toInt();
    return values[index] / 1000.0;
  }
}

class _PerfSample {
  const _PerfSample({
    required this.preprocessMicros,
    required this.inferenceMicros,
    required this.handInferenceMicros,
    required this.totalMicros,
  });

  final int preprocessMicros;
  final int inferenceMicros;
  final int handInferenceMicros;
  final int totalMicros;
}

class _SampleSize {
  const _SampleSize(this.width, this.height);

  final int width;
  final int height;
}

_RgbSample? _sampleCameraPackageImage(
  camera.CameraImage image,
  SampleScale scale,
  _SampleColorOrder colorOrder,
) {
  final _SampleSize size = _modelInputSize(image.width, image.height, scale);
  final _RgbSample sample = _RgbSample.allocate(
    width: size.width,
    height: size.height,
    scaleDivisor: scale.divisor,
    colorOrder: colorOrder,
  );
  final Uint8List out = sample.rgb;

  try {
    switch (image.format.group) {
      case camera.ImageFormatGroup.yuv420:
      case camera.ImageFormatGroup.nv21:
        if (image.planes.isEmpty) {
          sample.dispose();
          return null;
        }
        for (int y = 0; y < size.height; y += 1) {
          final int srcY = _mapSampleCoordinate(y, size.height, image.height);
          for (int x = 0; x < size.width; x += 1) {
            final int srcX = _mapSampleCoordinate(x, size.width, image.width);
            final _Rgb rgb = _rgbFromCameraYuv(image, srcX, srcY);
            _setRgb(out, size.width, x, y, rgb.r, rgb.g, rgb.b, colorOrder);
          }
        }
      case camera.ImageFormatGroup.bgra8888:
        if (image.planes.isEmpty) {
          sample.dispose();
          return null;
        }
        final camera.Plane plane = image.planes.first;
        final int bytesPerPixel = plane.bytesPerPixel ?? 4;
        for (int y = 0; y < size.height; y += 1) {
          final int srcY = _mapSampleCoordinate(y, size.height, image.height);
          final int srcRow = srcY * plane.bytesPerRow;
          for (int x = 0; x < size.width; x += 1) {
            final int srcX = _mapSampleCoordinate(x, size.width, image.width);
            final int offset = srcRow + srcX * bytesPerPixel;
            if (offset + 2 >= plane.bytes.length) {
              continue;
            }
            final int b = plane.bytes[offset];
            final int g = plane.bytes[offset + 1];
            final int r = plane.bytes[offset + 2];
            _setRgb(out, size.width, x, y, r, g, b, colorOrder);
          }
        }
      case camera.ImageFormatGroup.unknown:
      case camera.ImageFormatGroup.jpeg:
        if (image.planes.isEmpty) {
          sample.dispose();
          return null;
        }
        final camera.Plane plane = image.planes.first;
        for (int y = 0; y < size.height; y += 1) {
          final int srcY = _mapSampleCoordinate(y, size.height, image.height);
          final int srcRow = srcY * plane.bytesPerRow;
          for (int x = 0; x < size.width; x += 1) {
            final int srcX = _mapSampleCoordinate(x, size.width, image.width);
            final int offset = srcRow + srcX;
            if (offset < plane.bytes.length) {
              final int yValue = plane.bytes[offset];
              _setRgb(
                out,
                size.width,
                x,
                y,
                yValue,
                yValue,
                yValue,
                colorOrder,
              );
            }
          }
        }
    }
  } on Object {
    sample.dispose();
    rethrow;
  }

  return sample;
}

_RgbSample _sampleMacImageData(
  camera_macos.CameraImageData image,
  SampleScale scale,
  _SampleColorOrder colorOrder,
) {
  final _SampleSize size = _modelInputSize(image.width, image.height, scale);
  final _RgbSample sample = _RgbSample.allocate(
    width: size.width,
    height: size.height,
    scaleDivisor: scale.divisor,
    colorOrder: colorOrder,
  );
  final Uint8List out = sample.rgb;
  const int bytesPerPixel = 4;

  try {
    for (int y = 0; y < size.height; y += 1) {
      final int srcY = _mapSampleCoordinate(y, size.height, image.height);
      final int srcRow = srcY * image.bytesPerRow;
      for (int x = 0; x < size.width; x += 1) {
        final int srcX = _mapSampleCoordinate(x, size.width, image.width);
        final int offset = srcRow + srcX * bytesPerPixel;
        if (offset + 3 >= image.bytes.length) {
          continue;
        }
        final int r = image.bytes[offset + 1];
        final int g = image.bytes[offset + 2];
        final int b = image.bytes[offset + 3];
        _setRgb(out, size.width, x, y, r, g, b, colorOrder);
      }
    }
  } on Object {
    sample.dispose();
    rethrow;
  }

  return sample;
}

_RgbSample _sampleDecodedImage(
  image_lib.Image image,
  SampleScale scale,
  _SampleColorOrder colorOrder,
) {
  final _SampleSize size = _modelInputSize(image.width, image.height, scale);
  final _RgbSample sample = _RgbSample.allocate(
    width: size.width,
    height: size.height,
    scaleDivisor: scale.divisor,
    colorOrder: colorOrder,
  );
  final Uint8List out = sample.rgb;

  try {
    for (int y = 0; y < size.height; y += 1) {
      final int srcY = _mapSampleCoordinate(y, size.height, image.height);
      for (int x = 0; x < size.width; x += 1) {
        final int srcX = _mapSampleCoordinate(x, size.width, image.width);
        final image_lib.Pixel pixel = image.getPixel(srcX, srcY);
        _setRgb(
          out,
          size.width,
          x,
          y,
          pixel.r.round(),
          pixel.g.round(),
          pixel.b.round(),
          colorOrder,
        );
      }
    }
  } on Object {
    sample.dispose();
    rethrow;
  }

  return sample;
}

_SampleSize _modelInputSize(
  int sourceWidth,
  int sourceHeight,
  SampleScale scale,
) {
  final int maxSide = scale.maxInputSide;
  if (sourceWidth <= 0 || sourceHeight <= 0) {
    return _SampleSize(maxSide, maxSide);
  }

  if (sourceWidth >= sourceHeight) {
    return _SampleSize(
      maxSide,
      _nearestMultipleOf32(sourceHeight * maxSide / sourceWidth),
    );
  }

  return _SampleSize(
    _nearestMultipleOf32(sourceWidth * maxSide / sourceHeight),
    maxSide,
  );
}

int _nearestMultipleOf32(double value) {
  return math.max(32, (value / 32.0).round() * 32);
}

int _mapSampleCoordinate(int value, int sampleSize, int sourceSize) {
  if (sampleSize <= 1 || sourceSize <= 1) {
    return 0;
  }
  return ((value * (sourceSize - 1)) / (sampleSize - 1)).round().clamp(
    0,
    sourceSize - 1,
  );
}

class _Rgb {
  const _Rgb(this.r, this.g, this.b);

  final int r;
  final int g;
  final int b;
}

_Rgb _rgbFromSample(_RgbSample sample, int x, int y) {
  final int offset = (y * sample.width + x) * 3;
  if (offset + 2 >= sample.rgb.length) {
    return const _Rgb(0, 0, 0);
  }
  if (sample.colorOrder == _SampleColorOrder.rgb) {
    return _Rgb(
      sample.rgb[offset],
      sample.rgb[offset + 1],
      sample.rgb[offset + 2],
    );
  }
  return _Rgb(
    sample.rgb[offset + 2],
    sample.rgb[offset + 1],
    sample.rgb[offset],
  );
}

_Rgb _rgbFromCameraYuv(camera.CameraImage image, int srcX, int srcY) {
  final camera.Plane yPlane = image.planes.first;
  final int yOffset = srcY * yPlane.bytesPerRow + srcX;
  final int yValue = yOffset < yPlane.bytes.length ? yPlane.bytes[yOffset] : 0;

  if (image.planes.length < 3) {
    return _Rgb(yValue, yValue, yValue);
  }

  final camera.Plane uPlane = image.planes[1];
  final camera.Plane vPlane = image.planes[2];
  final int uvX = srcX ~/ 2;
  final int uvY = srcY ~/ 2;
  final int uPixelStride = uPlane.bytesPerPixel ?? 1;
  final int vPixelStride = vPlane.bytesPerPixel ?? 1;
  final int uOffset = uvY * uPlane.bytesPerRow + uvX * uPixelStride;
  final int vOffset = uvY * vPlane.bytesPerRow + uvX * vPixelStride;
  final int u = uOffset < uPlane.bytes.length ? uPlane.bytes[uOffset] : 128;
  final int v = vOffset < vPlane.bytes.length ? vPlane.bytes[vOffset] : 128;

  final double yf = yValue.toDouble();
  final double uf = u - 128.0;
  final double vf = v - 128.0;
  return _Rgb(
    _byte(yf + 1.402 * vf),
    _byte(yf - 0.344136 * uf - 0.714136 * vf),
    _byte(yf + 1.772 * uf),
  );
}

void _setRgb(
  Uint8List out,
  int width,
  int x,
  int y,
  int r,
  int g,
  int b,
  _SampleColorOrder colorOrder,
) {
  final int offset = (y * width + x) * 3;
  if (offset + 2 >= out.length) {
    return;
  }
  out[offset] = (colorOrder == _SampleColorOrder.rgb ? r : b).clamp(0, 255);
  out[offset + 1] = g.clamp(0, 255);
  out[offset + 2] = (colorOrder == _SampleColorOrder.rgb ? b : r).clamp(0, 255);
}

int _byte(double value) {
  return value.round().clamp(0, 255);
}

class _PoseOverlayPainter extends CustomPainter {
  const _PoseOverlayPainter(this.result);

  static const double _minPointScore = 0.25;
  static const List<(BodyKeypoint, BodyKeypoint)> _skeleton =
      <(BodyKeypoint, BodyKeypoint)>[
        (BodyKeypoint.leftShoulder, BodyKeypoint.rightShoulder),
        (BodyKeypoint.leftShoulder, BodyKeypoint.leftElbow),
        (BodyKeypoint.leftElbow, BodyKeypoint.leftWrist),
        (BodyKeypoint.rightShoulder, BodyKeypoint.rightElbow),
        (BodyKeypoint.rightElbow, BodyKeypoint.rightWrist),
        (BodyKeypoint.leftShoulder, BodyKeypoint.leftHip),
        (BodyKeypoint.rightShoulder, BodyKeypoint.rightHip),
        (BodyKeypoint.leftHip, BodyKeypoint.rightHip),
        (BodyKeypoint.leftHip, BodyKeypoint.leftKnee),
        (BodyKeypoint.leftKnee, BodyKeypoint.leftAnkle),
        (BodyKeypoint.rightHip, BodyKeypoint.rightKnee),
        (BodyKeypoint.rightKnee, BodyKeypoint.rightAnkle),
        (BodyKeypoint.nose, BodyKeypoint.leftEye),
        (BodyKeypoint.nose, BodyKeypoint.rightEye),
        (BodyKeypoint.leftEye, BodyKeypoint.leftEar),
        (BodyKeypoint.rightEye, BodyKeypoint.rightEar),
      ];
  static const List<(int, int)> _handSkeleton = <(int, int)>[
    (0, 1),
    (1, 2),
    (2, 3),
    (3, 4),
    (0, 5),
    (5, 6),
    (6, 7),
    (7, 8),
    (5, 9),
    (9, 10),
    (10, 11),
    (11, 12),
    (9, 13),
    (13, 14),
    (14, 15),
    (15, 16),
    (13, 17),
    (17, 18),
    (18, 19),
    (19, 20),
    (0, 17),
  ];

  final PoseFrameResult? result;

  @override
  void paint(Canvas canvas, Size size) {
    final PoseFrameResult? frame = result;
    if (frame == null || frame.people.isEmpty) {
      return;
    }

    final Rect destination = _destinationRect(frame, size);
    for (int i = 0; i < frame.people.length; i += 1) {
      final PosePerson person = frame.people[i];
      final Color color = _personColor(i);
      _drawPerson(canvas, destination, person, color);
    }
  }

  void _drawPerson(
    Canvas canvas,
    Rect destination,
    PosePerson person,
    Color color,
  ) {
    Offset map(double x, double y) {
      return Offset(
        destination.left + x * destination.width,
        destination.top + y * destination.height,
      );
    }

    Rect mapRect(Rect rect) {
      return Rect.fromLTRB(
        destination.left + rect.left * destination.width,
        destination.top + rect.top * destination.height,
        destination.left + rect.right * destination.width,
        destination.top + rect.bottom * destination.height,
      );
    }

    final Paint boxPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = color;
    final Paint skeletonPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..color = color;
    final Paint pointPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = Colors.white;
    final Paint handPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Colors.amberAccent;
    final Paint handDetailPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = Colors.amberAccent;
    final Paint handLandmarkLinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = Colors.yellowAccent;
    final Paint handLandmarkPointPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = Colors.yellowAccent;

    if (person.box != Rect.zero) {
      canvas.drawRect(mapRect(person.box), boxPaint);
    }

    for (final (BodyKeypoint aType, BodyKeypoint bType) in _skeleton) {
      final PoseKeypoint a = person.point(aType);
      final PoseKeypoint b = person.point(bType);
      if (a.score < _minPointScore || b.score < _minPointScore) {
        continue;
      }
      canvas.drawLine(map(a.x, a.y), map(b.x, b.y), skeletonPaint);
    }

    for (final PoseKeypoint point in person.keypoints) {
      if (point.score < _minPointScore) {
        continue;
      }
      canvas.drawCircle(map(point.x, point.y), 4.5, pointPaint);
    }

    for (final HandRegion hand in person.hands) {
      final Rect roi = mapRect(hand.roi);
      canvas.drawRect(roi, handPaint);
      if (hand.landmarks.length >= 21) {
        for (final (int aIndex, int bIndex) in _handSkeleton) {
          canvas.drawLine(
            map(hand.landmarks[aIndex].dx, hand.landmarks[aIndex].dy),
            map(hand.landmarks[bIndex].dx, hand.landmarks[bIndex].dy),
            handLandmarkLinePaint,
          );
        }
        for (final Offset point in hand.landmarks) {
          canvas.drawCircle(
            map(point.dx, point.dy),
            2.8,
            handLandmarkPointPaint,
          );
        }
      }
      final Offset? actionPoint = hand.actionPoint;
      if (actionPoint != null &&
          hand.shape != HandShape.unknown &&
          hand.shapeConfidence >= 0.35) {
        canvas.drawCircle(
          map(actionPoint.dx, actionPoint.dy),
          5.5,
          handDetailPaint,
        );
      }
      _drawLabel(
        canvas,
        hand.label,
        Offset(roi.left, math.max(0, roi.top - 18)),
        Colors.amberAccent,
        12,
      );
    }

    final Rect labelAnchor = person.box == Rect.zero
        ? Rect.fromCenter(center: map(0.5, 0.1), width: 1, height: 1)
        : mapRect(person.box);
    _drawLabel(
      canvas,
      'person ${person.index + 1} ${(person.score * 100).toStringAsFixed(0)}%',
      Offset(labelAnchor.left, math.max(0, labelAnchor.top - 24)),
      color,
      15,
    );
  }

  void _drawLabel(
    Canvas canvas,
    String text,
    Offset offset,
    Color color,
    double fontSize,
  ) {
    final TextPainter painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  Rect _destinationRect(PoseFrameResult result, Size canvasSize) {
    final Size input = Size(
      result.frameWidth.toDouble(),
      result.frameHeight.toDouble(),
    );
    final FittedSizes fitted = applyBoxFit(BoxFit.cover, input, canvasSize);
    return Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & canvasSize,
    );
  }

  Color _personColor(int index) {
    return switch (index % 6) {
      0 => Colors.lightBlueAccent,
      1 => Colors.greenAccent,
      2 => Colors.pinkAccent,
      3 => Colors.orangeAccent,
      4 => Colors.purpleAccent,
      _ => Colors.tealAccent,
    };
  }

  @override
  bool shouldRepaint(covariant _PoseOverlayPainter oldDelegate) {
    return oldDelegate.result != result;
  }
}
