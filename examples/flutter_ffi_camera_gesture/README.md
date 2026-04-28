# Flutter FFI Camera Gesture Example

This example validates the proposed passthrough plus sidecar gesture path:

```text
Camera preview/output path
  -> realtime CameraPreview background

Sidecar gesture path
  -> selected frames only
  -> native RGB or BGR model input buffer, 256px or 512px max side
  -> backend-specific detector worker
  -> MoveNet MultiPose Lightning or pose_detection YOLOv8n + BlazePose Lite
  -> optional wrist-ROI hand detail pass on MoveNet without a second pose inference
  -> optional hand_detection pass on pose-derived wrist ROIs only
  -> overlay multi-person skeletons, body boxes, hand ROI markers
```

The original C FFI luminance/motion detector is still kept in the plugin package as a low-level routing reference, but the example app now uses a real pose model through `flutter_litert`.

```text
MoveNet MultiPose Lightning
  -> up to 6 people from one model pass
  -> 17 body keypoints per person
  -> shoulders, elbows, wrists, hips, knees, ankles
  -> wrist-driven hand ROI markers
  -> lightweight hand-shape candidates in Hand mode

pose_detection YOLOv8n + BlazePose Lite
  -> up to 10 people from one detector request
  -> YOLOv8n person boxes
  -> 33 BlazePose landmarks per person
  -> mapped into the same overlay/result schema for comparison

hand_detection ROI pass
  -> disabled by default, toggled with HandNet
  -> up to 4 pose-derived wrist ROIs per sampled frame
  -> 224x224 BGR crop per ROI
  -> 21 hand landmarks and built-in gesture labels
  -> overlay hand skeleton and action point
```

This is the first actual person/posture tracking implementation. `Hand` mode still provides a lightweight wrist-ROI candidate stage on the MoveNet backend, and the separate `HandNet` toggle enables the hand-specific `hand_detection` model on pose-derived wrist ROIs. The hand model returns 21 landmarks and built-in static gesture labels such as open palm, fist, pointing up, thumbs, victory, and I-love-you. Pinch/grab and product-specific gestures still need a state machine or classifier on top of landmarks.

This is a functional desktop example, not the final zero-copy camera backend. The Flutter camera packages still deliver frames through their own plugin boundaries. The current MoveNet path keeps LiteRT inference off the UI isolate by running a separate MoveNet worker isolate, and the downscaled RGB sample crosses into that worker as a native pointer address rather than a copied Dart byte message. The `pose_detection` and `hand_detection` paths use package background-isolate/OpenCV paths and receive downscaled BGR samples or ROI crops from this app. RGB/BGR conversion and downscale still happen after the camera frame reaches Dart. For production, the sidecar tap should downscale in the native camera callback before Dart receives any frame bytes.

## Features

- Camera selection from the available device list.
- Live camera stream as the full-window background.
- Selective sidecar frame sampling.
- Runtime pose backend selector: `MoveNet` or `PoseDetect`.
- `HandNet` toggle for optional hand-specific landmark/gesture inference after pose.
- 1/4 fast mode: 256px max-side sidecar input.
- 1/2 detail mode: 512px max-side sidecar input.
- Hand mode: 512px max-side MoveNet input plus wrist-ROI hand-shape candidate refinement.
- LiteRT Flutter inference through `flutter_litert` in a background worker isolate.
- Native-heap sidecar RGB/BGR buffers; MoveNet worker messages carry pointer address and length only.
- MoveNet MultiPose Lightning model asset.
- `pose_detection` 3.0.0 backend with bundled YOLOv8n and BlazePose Lite model assets.
- `hand_detection` 3.0.0 ROI backend with palm detector, 21 hand landmarks, and optional gesture classifier.
- Up to 6 people from one model pass.
- Up to 10 people through the `pose_detection` comparison backend.
- Up to 4 hand ROIs per sampled frame through the optional `HandNet` pass.
- Overlay rendering of detector output:
  - person bounding boxes
  - 17 body keypoints
  - body skeleton
  - wrist hand-ROI boxes
  - optional 21-point hand skeletons
  - coarse raised/extended hand labels
  - `Hand` mode palm/fist/pointing candidate labels
  - `HandNet` static gesture labels
  - hand action-point markers
  - processed/skipped counters
- Live sidecar load metrics:
  - RGB conversion/downscale preprocessing time
  - pose detector time
  - optional hand detector time
  - total sidecar processing time
  - p95 total processing time
  - duty percentage against the configured sampling interval

## Load Metrics

The bottom overlay shows a `Perf` line while the detector is running:

```text
Perf: pre 2.4ms  pose 14.8ms  hand 4.1ms  total 22.2ms  p95 28.0ms  duty 22%
```

Interpretation:

- `pre`: frame conversion and downscale into the model input. Snapshot fallback also includes JPEG read/decode time.
- `pose`: pose detector time. For MoveNet this is the TFLite model-pass time reported by the worker. For `pose_detection` this is the end-to-end package detector call around YOLOv8n, BlazePose, and OpenCV processing.
- `hand`: optional `hand_detection` ROI pass time across all processed wrist ROIs in that sampled frame.
- `total`: sidecar work for one sampled frame, including preprocessing, pointer handoff, pose detection, optional hand ROI detection, and result handling.
- `p95`: 95th percentile total time over the latest samples.
- `duty`: average total sidecar time divided by the current sample interval. A 100ms interval with 20ms total work is about 20% duty.

These metrics do not replace OS-level CPU/GPU profiling. Use them to compare `MoveNet` and `PoseDetect` under the same scene and scale, to compare `1/4`, `1/2`, and `Hand` modes, and to measure the incremental cost of `HandNet` on/off. For production validation, run profile or release builds and compare with macOS Instruments or Windows Performance Recorder/Task Manager while the full video pipeline is active.

The `total` metric is sidecar latency, not UI blocking time. While the app awaits worker results, the UI isolate can continue rendering the camera preview and processing input. If the worker is still busy when the next camera callback arrives, the sample is skipped instead of queued. The sample buffer is explicitly freed after pose inference and optional hand ROI processing finish.

## Current Detector Limitation

MoveNet MultiPose finds people and body posture, but it does not output 21 hand landmarks or 33 BlazePose/MediaPipe body landmarks. The selectable `pose_detection` backend provides 33 BlazePose landmarks, which is useful for comparison and finer body anchor checks. The optional `HandNet` pass adds a dedicated 21-point hand model only on the wrist ROIs found by the pose stage.

Current output:

- 6 people max from one MoveNet MultiPose pass.
- 17 COCO-style keypoints per person.
- left/right wrist-driven hand ROI estimates.
- coarse arm/hand pose labels from shoulder-elbow-wrist geometry.
- optional `Hand` mode candidate labels from simple ROI image features.

`pose_detection` comparison output:

- 10 people max configured in the example.
- 33 BlazePose landmarks per person, mapped into the existing 17-keypoint overlay subset.
- YOLOv8n person boxes.
- end-to-end detector timing around the package call.

`hand_detection` ROI output when `HandNet` is enabled:

- up to 4 wrist ROI crops per sampled frame.
- 21 hand landmarks per detected hand.
- built-in static gesture labels: closed fist, open palm, pointing up, thumbs up/down, victory, I-love-you.
- hand inference timing shown separately from pose timing.

Still needed for final gestures:

- pinch/grab and product-specific gesture classifiers from hand landmarks.
- temporal smoothing and state machine for click, dwell, grab-scroll, and wave.
- foot-specific gestures need either MediaPipe Pose 33 landmarks or a foot-aware pose model, because MoveNet only gives ankles.

## Platform Notes

macOS:

- Uses `camera_macos` for device enumeration, preview, and raw ARGB image streaming.
- Uses raw image streaming through `CameraMacOSController.startImageStream`.
- Requires camera entitlement and `NSCameraUsageDescription`, already configured in the example app.
- Uses `flutter_litert`, which bundles native runtime libraries through its platform plugin.
- Runs the MoveNet interpreter inside a dedicated Dart worker isolate. This avoids the macOS instability risk of sharing one native interpreter address across isolates.
- `pose_detection` and `hand_detection` depend on `opencv_dart`/native assets, so the first desktop test or build can spend extra time compiling or preparing OpenCV artifacts.
- Targets macOS 13.0 in this example.
- The demo downsamples after the frame reaches Dart. A production AVFoundation path should do the 1/4 or 1/2 downscale before crossing the Dart boundary.

Windows:

- Uses `camera_windows` for device enumeration and preview.
- `camera_windows` does not currently expose raw image streaming.
- The example falls back to low-rate `takePicture` snapshots for the sidecar detector path while keeping the same MoveNet detector and overlay code.
- `flutter_litert` bundles the Windows runtime library through its plugin CMake integration.
- `pose_detection` and `hand_detection` depend on `opencv_dart`/native assets, so the first desktop test or build can spend extra time compiling or preparing OpenCV artifacts.
- The MoveNet worker isolate is shared across desktop platforms, so detector inference does not run on the UI isolate.
- For production Windows, replace the snapshot fallback with a native Media Foundation/DirectShow sidecar tap as described in `research/camera-stream-reference.md`.

## Run

From the example app directory:

```bash
cd examples/flutter_ffi_camera_gesture/example
flutter run -d macos
```

The package root is an FFI plugin, not the runnable Flutter app. If you are in `examples/flutter_ffi_camera_gesture`, run:

```bash
cd example
flutter run -d macos
```

or use the helper script:

```bash
./run_example.sh -d macos
```

Windows:

```powershell
cd examples/flutter_ffi_camera_gesture/example
flutter run -d windows
```

## Build Check

macOS build verified locally:

```bash
cd examples/flutter_ffi_camera_gesture/example
flutter build macos
```

The generated app is written to:

```text
examples/flutter_ffi_camera_gesture/example/build/macos/Build/Products/Release/flutter_ffi_camera_gesture_example.app
```

## Native API

The exported C API is still defined in:

- `src/flutter_ffi_camera_gesture.h`
- `src/flutter_ffi_camera_gesture.c`

It remains useful as a minimal native FFI example, but the current example app's person detectors are implemented in Dart:

- `example/lib/movenet_multipose.dart`
- `example/lib/pose_detection_blazepose.dart`
- `example/lib/hand_landmark_detector.dart`
- `example/assets/models/movenet_multipose_lightning_tflite_float16_1.tflite`

Legacy C entry point:

```c
int32_t gesture_detector_process_luma(
    GestureDetector* detector,
    const uint8_t* luma,
    int32_t width,
    int32_t height,
    int32_t row_stride,
    int32_t scale_divisor,
    int64_t timestamp_us,
    GestureFrameResult* out_result);
```

The Dart wrapper is in:

- `lib/flutter_ffi_camera_gesture.dart`

The Flutter app is in:

- `example/lib/main.dart`

## Regenerate Bindings

When the C header changes:

```bash
cd examples/flutter_ffi_camera_gesture
dart run ffigen --config ffigen.yaml
```
