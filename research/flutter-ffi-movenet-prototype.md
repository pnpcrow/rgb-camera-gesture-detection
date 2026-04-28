# Flutter FFI MoveNet MultiPose Prototype

Last updated: 2026-04-28

This file records the first executable person/posture tracking implementation added to `examples/flutter_ffi_camera_gesture/example`. It now also records the selectable `pose_detection` backend and optional `hand_detection` wrist-ROI backend added for direct runtime comparison.

## What Changed

The example app now uses `flutter_litert` to run MoveNet MultiPose Lightning on sampled camera frames, `pose_detection` 3.0.0 to compare a YOLOv8n + BlazePose Lite pipeline, and `hand_detection` 3.0.0 to run optional 21-point hand landmark/gesture inference on pose-derived wrist ROIs. `flutter_litert` is the LiteRT-aligned Flutter package used here as the replacement for `tflite_flutter`.

Implemented files:

- `examples/flutter_ffi_camera_gesture/example/lib/movenet_multipose.dart`
- `examples/flutter_ffi_camera_gesture/example/lib/pose_detection_blazepose.dart`
- `examples/flutter_ffi_camera_gesture/example/lib/hand_landmark_detector.dart`
- `examples/flutter_ffi_camera_gesture/example/lib/main.dart`
- `examples/flutter_ffi_camera_gesture/example/assets/models/movenet_multipose_lightning_tflite_float16_1.tflite`
- `examples/flutter_ffi_camera_gesture/example/pubspec.yaml`
- `examples/flutter_ffi_camera_gesture/example/macos/Runner.xcodeproj/project.pbxproj`
- `examples/flutter_ffi_camera_gesture/example/windows/CMakeLists.txt`

Runtime path:

```text
camera preview path
  -> CameraPreview / CameraMacOSView background

sidecar pose path
  -> latest-only time gate
  -> native RGB sample buffer
  -> pointer-address handoff, no isolate byte copy
  -> 256px max-side fast mode or 512px max-side detail mode
  -> MoveNet worker isolate
  -> flutter_litert interpreter owned by that worker
  -> one MoveNet MultiPose Lightning pass
  -> up to 6 people
  -> 17 body keypoints per person
  -> optional wrist-ROI hand detail stage
  -> person boxes, skeleton overlay, wrist hand-ROI markers, hand-shape candidates

sidecar pose path, pose_detection comparison backend
  -> latest-only time gate
  -> native BGR sample buffer
  -> 256px max-side fast mode or 512px max-side detail mode
  -> pose_detection package detector
  -> package background isolate + OpenCV Mat path
  -> YOLOv8n person detector
  -> BlazePose Lite landmarks
  -> up to 10 people configured in this example
  -> 33 landmarks per person, mapped to the same overlay schema

optional hand ROI path
  -> HandNet toggle
  -> pose-derived wrist ROIs only
  -> up to 4 ROIs per sampled frame
  -> 224x224 BGR crop per ROI
  -> hand_detection package detector
  -> package background isolate + OpenCV Mat path
  -> 21 hand landmarks and built-in static gesture labels
  -> hand skeleton/action-point overlay
```

## Why MoveNet MultiPose Was Used Here

The earlier C FFI luminance/motion detector could validate frame routing, but it could not reliably identify people. MoveNet MultiPose is a better desktop prototype step because it directly detects multiple people and their body keypoints from RGB frames.

The model card states:

- TF Lite input is `uint8`.
- Input shape is dynamic `1xHxWx3`.
- `H` and `W` must be multiples of 32.
- Recommended preprocessing keeps the larger side near 256px.
- Output shape is `[1, 6, 56]`.
- It detects up to 6 people simultaneously.
- It outputs 17 COCO-style keypoints per person.

Source: [MoveNet MultiPose model card](https://storage.googleapis.com/movenet/MoveNet.MultiPose%20Model%20Card.pdf)

## Model Asset Version

Current asset:

- File: `examples/flutter_ffi_camera_gesture/example/assets/models/movenet_multipose_lightning_tflite_float16_1.tflite`
- Official handle checked on 2026-04-28: `google/movenet/tfLite/multipose-lightning-tflite-float16/1`
- SHA-256: `d4489f89e6bd6777a8b9a1a16189832131f84ff90d82fae729e670b84d7948dd`

Kaggle/TF Hub checks:

- `google/movenet/tfLite/multipose-lightning-tflite-float16/1` downloads successfully and matches the repository asset byte-for-byte.
- `google/movenet/tfLite/multipose-lightning-tflite-float16/2` returned 404, so there is no newer public TFLite MultiPose Lightning float16 version at the checked path.
- `google/movenet/tensorFlow2/multipose-lightning/1` exists as a SavedModel, but it is not a drop-in replacement for the Flutter LiteRT `.tflite` path.
- SinglePose MoveNet has newer version numbers in TF Hub examples, but it is not suitable for the current multi-person requirement.

## Current Detection Output

Per sampled frame:

- `people`: up to 6 from one MoveNet MultiPose pass
- `score`: person confidence
- `box`: normalized person bounding box
- `keypoints`: 17 body keypoints:
  - nose
  - eyes
  - ears
  - shoulders
  - elbows
  - wrists
  - hips
  - knees
  - ankles
- `hands`: wrist regions derived from shoulder-elbow-wrist geometry, optionally refined into palm/fist/pointing candidates in `Hand` mode
- `inferenceMicros`: TFLite inference time for the single MoveNet pass
- `handInferenceMicros`: optional `hand_detection` ROI pass time when `HandNet` is enabled
- `handDetections`: number of wrist ROIs that produced hand landmarks

The overlay draws:

- person boxes
- skeleton lines
- keypoint dots
- wrist ROI boxes
- coarse hand labels such as raised, left, right, up, down
- `Hand` mode palm/fist/pointing candidate labels and action-point markers
- optional 21-point hand skeletons and gesture labels from `hand_detection`

## Important Limitation

MoveNet MultiPose is not a hand-shape model. The `pose_detection` comparison backend gives more body landmarks through BlazePose, but it is also not a 21-point hand landmark model. The optional `hand_detection` ROI pass fills this gap for hands by running a dedicated palm detector, hand landmark model, and gesture classifier only around pose-derived wrist regions.

It does not output:

- 21 hand landmarks
- finger joints
- palm normal
- pinch distance
- open palm/fist classification
- heel or foot-index landmarks

Therefore, the default hand output is still a wrist-driven ROI and coarse arm/hand direction. The current `Hand` mode is an interim refinement step: it analyzes image features inside the wrist ROI and emits candidate labels such as `palm?`, `fist?`, and `point?`. `HandNet` is the higher-precision option: it runs `hand_detection` on the wrist ROI and can output 21 landmarks plus built-in static gestures. It is disabled by default so its incremental cost can be measured cleanly.

## pose_detection Comparison Backend

The example now includes `pose_detection` 3.0.0 as a selectable backend named `PoseDetect`. The package advertises a two-stage on-device pipeline: YOLOv8n for person boxes and BlazePose for 33 landmarks, with inference handled in a background isolate. The example initializes it with `PoseLandmarkModel.lite`, `boxesAndLandmarks`, `maxDetections=10`, and XNNPACK with two CPU threads.

Why this backend is useful:

- It can be compared in the same UI, camera scene, scale mode, and sampling cadence as MoveNet.
- It exposes 33 BlazePose landmarks, giving better body/leg/foot anchor options than the 17-keypoint MoveNet output.
- It helps estimate the cost of a detector-plus-landmarker pipeline before integrating MediaPipe Tasks or a native ONNX path.

Expected tradeoff:

- MoveNet is usually the lower-load path because it is one compact multi-person pose pass.
- `pose_detection` is expected to cost more per sampled frame because it runs person detection plus landmark extraction and uses an OpenCV Mat input path.
- The `pose` metric is not identical between the two backends: MoveNet reports the LiteRT model-pass time from the worker; `pose_detection` reports the elapsed package detector call around YOLOv8n, BlazePose, and OpenCV processing.

Implementation note:

- MoveNet keeps the app-managed pointer-address handoff into its worker isolate.
- `pose_detection` is fed a downscaled native-buffer BGR view from this app, then the package internally manages its own isolate and `TransferableTypedData`/OpenCV path.

## hand_detection ROI Backend

The example now includes `hand_detection` 3.0.0 as an optional pass controlled by the `HandNet` toggle. It is initialized with `HandMode.boxesAndLandmarks`, `HandLandmarkModel.full`, built-in gesture recognition enabled, `maxDetections=1` per crop, and XNNPACK with two CPU threads.

Runtime behavior:

- Pose runs first and produces wrist ROIs from shoulder/elbow/wrist geometry.
- The app sorts ROIs by pose hand confidence and keeps at most 4 ROIs per sampled frame.
- Each ROI is expanded by 1.6x and cropped to a 224x224 BGR image.
- Each crop is sent to `hand_detection.detectFromMatBytes()`.
- Returned 21 landmarks are mapped back to the sampled frame coordinate space and drawn as a hand skeleton.
- Built-in static gestures are mapped to labels: closed fist, open palm, pointing up, thumbs up/down, victory, and I-love-you.

Expected tradeoff:

- The ROI path should be cheaper than running a full-frame hand detector because it limits copied pixels and the number of hands.
- It still adds a second detector pipeline after pose, so it should remain off by default until target hardware p95/duty measurements show enough headroom.
- The package path uses its own background isolate and `TransferableTypedData`/OpenCV Mat processing, while the MoveNet pose pass remains the app-managed pointer-address worker path.

## Performance Policy

The example keeps the original 30fps preview path separate from the sampled inference path.

Current sampling modes:

| Mode | Model input target | Use |
| --- | ---: | --- |
| 1/4 | 256px max side, dimensions rounded to multiples of 32 | Default fast mode |
| 1/2 | 512px max side, dimensions rounded to multiples of 32 | Single-pass detail/reacquisition mode |
| Hand | 512px max side, one MoveNet pass plus wrist-ROI refinement | Lightweight hand-shape candidate pipeline |

The same scale selector is used when `PoseDetect` is selected so that the two backends can be compared at the same input size. `Hand` scale does not add MoveNet's wrist-ROI refinement on the `PoseDetect` backend; it simply supplies the larger 512px sidecar sample to the package detector.

The `HandNet` toggle is independent of the scale selector. It can be enabled on top of either pose backend and processes only the hand ROIs produced by that pose backend.

The model inference path still runs after frames cross into Dart. For production, downscale and RGB conversion should move into the native MF/DS or AVFoundation camera callback before Dart sees the frame bytes.

The detector now runs the LiteRT interpreter inside a dedicated Dart worker isolate. The UI isolate creates the downscaled RGB sample in native heap memory, sends only the pointer address, byte length, width, and height to the worker, and awaits only the compact output rows. While awaiting, the camera preview can keep rendering. The worker owns its own interpreter instead of sharing a native interpreter address; this avoids the macOS stability risk noted by `flutter_litert` for cross-isolate interpreter-address sharing.

Current threading boundary:

```text
Flutter UI isolate
  -> camera plugin callback / preview texture
  -> selected-frame RGB conversion + downscale into native heap buffer
  -> latest-only worker request with pointer address + length

MoveNet worker isolate
  -> owns flutter_litert Interpreter
  -> wraps pointer address as Uint8List view without isolate byte copy
  -> resize/allocate tensors when input size changes
  -> run one MoveNet MultiPose pass
  -> return output rows + inference timing

Flutter UI isolate
  -> parse people/keypoints
  -> optional wrist-ROI candidate refinement
  -> free native sample buffer
  -> overlay update
```

This is still not equivalent to moving camera capture into an isolate. Flutter camera preview and plugin control remain tied to the platform plugin/native texture path. If camera callbacks or frame conversion begin to affect UI pacing, the next production step is a native AVFoundation or MF/DirectShow sidecar tap that copies only a downscaled sample to the gesture worker, not a Flutter isolate that tries to own `CameraPreview`.

The earlier two-tile `10p` mode was removed because it added a second pose inference without enough practical benefit. The prototype now keeps a strict one-pose-pass policy and spends any extra budget on wrist-ROI refinement instead.

## Runtime Load Instrumentation

The example now displays sidecar load metrics in the bottom overlay:

```text
Perf: pre 2.4ms  pose 14.8ms  hand 4.1ms  total 22.2ms  p95 28.0ms  duty 22%
```

Metric meanings:

- `pre`: time spent converting the sampled camera frame into RGB model input and downscaling it. Snapshot fallback also includes JPEG read/decode time.
- `pose`: pose detector time. For MoveNet this is the single-pass LiteRT inference time. For `pose_detection` this is the elapsed package detector call.
- `hand`: optional `hand_detection` ROI pass time across all processed hand crops in that sampled frame.
- `total`: preprocess time plus pointer handoff, worker inference wait, and detector result handling for one sampled sidecar frame.
- `p95`: 95th percentile of total sidecar time over the rolling window.
- `duty`: average total sidecar time divided by the current sample interval.

The metric is meant to answer whether the sampled gesture path is approaching its own time budget. `total` is sidecar latency, not direct UI blocking time, because inference runs in the worker isolate. The isolate handoff itself is address metadata only; LiteRT may still copy from the supplied input view into its input tensor internally. It is not a substitute for process CPU/GPU counters. For final validation, run the app in profile or release mode while the real camera/imaging path is active, then compare these in-app metrics with macOS Instruments or Windows Performance Recorder/Task Manager.

## Platform Notes

macOS:

- `flutter_litert` bundles the native runtime library through its macOS platform plugin.
- The previous manual `example/blobs/libtensorflowlite_c-mac.dylib` bundle was removed.
- The worker isolate creates its own LiteRT interpreter from model bytes instead of sharing a native interpreter address across isolates.
- The example deployment target is macOS 13.0.
- Local build succeeded. Remaining warnings are from the `camera_macos` package's deprecated AVFoundation calls.

Windows:

- `flutter_litert` bundles the native Windows runtime library through its CMake integration.
- The example no longer expects a vendored `blobs/libtensorflowlite_c-win.dll`.
- The same MoveNet worker isolate path is used on Windows; however, the current `camera_windows` package path still lacks raw image streaming, so production should replace the snapshot fallback with a native MF/DirectShow sidecar tap.

## Next Implementation Step

Next gesture work should build behavior on top of the hand landmarks now available through `HandNet`:

1. Smooth hand landmarks with a One Euro filter or exponential smoother.
2. Add pinch/grab classifiers from thumb/index distances and finger curl.
3. Add dwell, click, grab-scroll, and wave state machines.
4. Keep `HandNet` gated by pose confidence, max ROI count, and worker-idle sampling.
5. Evaluate replacing package-level ROI inference with a native ROI path if `HandNet` p95/duty is too high.

## References

- [MoveNet MultiPose model card](https://storage.googleapis.com/movenet/MoveNet.MultiPose%20Model%20Card.pdf)
- [TensorFlow Hub MoveNet tutorial](https://www.tensorflow.org/hub/tutorials/movenet)
- [flutter_litert package](https://pub.dev/packages/flutter_litert)
- [pose_detection package](https://pub.dev/packages/pose_detection)
- [hand_detection package](https://pub.dev/packages/hand_detection)
- [LiteRT overview](https://ai.google.dev/edge/litert/overview)
- [MediaPipe Hand Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/hand_landmarker)
