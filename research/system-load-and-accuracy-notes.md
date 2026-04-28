# System Load and Accuracy Notes

This document records practical load estimates and accuracy risks for the gesture path.

## Frame Size and Copy Cost

The most important performance risk is not only model inference. It is also frame movement. Copying every FHD camera frame into a gesture path is expensive and unnecessary.

Assumptions:

- FHD frame: 1920 x 1080.
- BGRA: 4 bytes per pixel.
- FHD 1/2 scale: 960 x 540.
- FHD 1/4 scale: 480 x 270.
- 16:9 downscale with max side 512px: about 512 x 288, close to FHD 1/4 scale.
- Square model input examples: 256 x 256 or 512 x 512.

| Frame shape | Pixels | BGRA bytes per frame | At 8fps | At 10fps | At 15fps | At 30fps | Notes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 1920 x 1080 | 2,073,600 | 8.29MB | 66MB/s | 83MB/s | 124MB/s | 249MB/s | Avoid for gesture-only transfer |
| 960 x 540, FHD 1/2 | 518,400 | 2.07MB | 16.6MB/s | 20.7MB/s | 31.1MB/s | 62.2MB/s | Fallback when 1/4 lacks detail |
| 480 x 270, FHD 1/4 | 129,600 | 0.52MB | 4.1MB/s | 5.2MB/s | 7.8MB/s | 15.6MB/s | Recommended default sidecar sample |
| 512 x 288 | 147,456 | 0.59MB | 4.7MB/s | 5.9MB/s | 8.8MB/s | 17.7MB/s | Similar to 1/4 with 512px max side |
| 512 x 512 | 262,144 | 1.05MB | 8.4MB/s | 10.5MB/s | 15.7MB/s | 31.5MB/s | Conservative square input estimate |
| 256 x 256 ROI | 65,536 | 0.26MB | 2.1MB/s | 2.6MB/s | 3.9MB/s | 7.9MB/s | Good tracked-hand landmark sample |
| Landmarks only | 33 pose + optional 21 points per hand plus metadata | < 8KB typical | negligible | negligible | negligible | negligible | Preferred app-boundary payload |

Conclusion:

- Never transfer every FHD BGRA frame for gesture processing.
- First reduce to FHD 1/4 scale for pose, then crop wrist-driven hand ROI when needed.
- Use FHD 1/2 scale only as a temporary fallback. It has 4x the pixels of 1/4 scale.
- After inference, transfer landmarks/events instead of images.

## Candidate Load Estimates

These are planning estimates, not final benchmark numbers. They must be verified on the target Windows hardware while the real camera/imaging pipeline is active.

| Candidate | Inference cadence | CPU risk | GPU risk | Copy risk | Expected fit |
| --- | --- | --- | --- | --- | --- |
| MediaPipe Pose Landmarker Lite, CPU | 8-10fps default, 15fps max after validation | Low-medium: one low-rate pose worker | Low | Low-medium at 1/4 scale | Best first-stage person/arm/foot tracker |
| MediaPipe Pose Landmarker Lite, GPU | 8-10fps default | Low | Medium: competes with existing GPU work | Medium-high if GPU readback/copy is needed | Test only after CPU baseline |
| MoveNet MultiPose Lightning, TFLite CPU | 8-10fps default | Medium: multi-person model, depends on input side | Low | Low-medium at 256px, higher at 512px | Implemented prototype for up to 6 people |
| MoveNet + lightweight wrist ROI refinement | 8fps default | Medium: one pose pass plus small ROI scan | Low | Low-medium at 512px | Current hand-shape candidate prototype |
| pose_detection YOLOv8n + BlazePose Lite, CPU | 8fps comparison path | Medium-high: detector plus landmark model and OpenCV Mat path | Low | Low-medium at 256px, higher at 512px | Implemented comparison backend for up to 10 people and 33 landmarks |
| hand_detection full + gesture classifier on wrist ROI, CPU | 8fps only when HandNet is enabled | Medium: up to 4 ROI crops, palm + landmark + gesture models | Low | Low: 224x224 ROI crops | Implemented optional hand landmark/gesture backend |
| MediaPipe Hand Landmarker ROI, CPU | 8-10fps only when pose wrist is stable | Low-medium with one or two small ROIs | Low | Low if ROI cropped natively | Best hand refinement stage |
| MediaPipe Hand Landmarker ROI, GPU | 8-10fps only when needed | Low | Medium: competes with existing GPU work | Medium-high if GPU readback/copy is needed | Secondary optimization test |
| MediaPipe Gesture Recognizer, CPU | 3-5fps or gated command confirmation | Low | Low | Medium | Secondary label source only |
| MediaPipe Gesture Recognizer, GPU | 3-5fps or gated | Low | Medium: official mobile numbers are not always faster than CPU | Medium-high | Avoid as default |
| OpenCV/ONNX pose + hand pipeline, CPU | 8-10fps pose, ROI hand only | Medium integration work, low-medium runtime | Low | Low if kept native | Good Windows production path after prototype |
| OpenCV/ONNX pose + hand pipeline, DirectML/OpenVINO | 8-10fps pose, ROI hand only | Low | Medium: provider/hardware dependent | Low-medium with I/O Binding | Good after measurement |
| Traditional OpenCV only | 15-30fps | Low-medium | Low | Low | Accuracy risk too high as primary |
| Large detector/classifier every frame | 30-60fps | High | High | High | Avoid first |

## 30fps Video Preservation Constraint

At 30fps, each output frame has a 33.3ms frame interval. Gesture routing must be designed so that model inference is outside that interval's critical path.

Hard rules:

- The capture/output thread may only publish a frame reference or a bounded downscaled sample to the gesture worker.
- Gesture inference must never block frame capture, preview, encoding, or virtual-camera output.
- The gesture queue must stay length 1; old frames are dropped.
- If a gesture worker is busy, the next sample is skipped instead of accumulating work.
- Gesture Recognizer or custom gesture classifiers should be gated by stable landmarks, not run on every routed frame.
- In the Flutter prototype, MoveNet inference runs in a dedicated Dart worker isolate that owns its own LiteRT interpreter. The downscaled RGB sample is allocated in native heap memory and the worker message carries pointer address/length only. This removes the model pass and isolate byte transfer from the UI isolate, but camera plugin callbacks and RGB downscale are still Dart-side work.
- If camera capture itself starts affecting UI pacing, move the sidecar tap into the native AVFoundation or MF/DirectShow capture callback. Do not try to make `CameraPreview` itself live in a secondary Flutter isolate.

Recommended model selection under this constraint:

1. Default: Pose Landmarker Lite, 8-10fps, `num_poses=1`, FHD 1/4 scale global input.
2. Hand refinement: Hand Landmarker only on wrist-driven ROI when pose wrist/elbow/shoulder confidence is stable.
3. Multi-person prototype: MoveNet MultiPose Lightning at 8-10fps with 256px fast mode; use 512px detail or `Hand` mode only when needed.
4. Comparison backend: `pose_detection` YOLOv8n + BlazePose Lite at the same cadence and scale to measure the cost/accuracy benefit of 33 landmarks and up to 10 people.
5. Hand detail option: `hand_detection` only on pose-derived wrist ROIs, capped to 4 ROIs per sampled frame, default off until p95/duty is measured.
6. Production Windows optimization: native ONNX Runtime path for pose + hand landmarks, preferably ROI-first and with I/O Binding if GPU execution is used.
7. Command gestures: Gesture Recognizer or custom classifier at 3-5fps only when body and hand landmarks are stable.

Scale policy:

- `1/4 scale`: default for global pose/person search because it reduces FHD pixels to 6.25%.
- `1/2 scale`: fallback for small/distant people, small hands, low confidence, or reacquisition because it preserves more spatial detail but costs 4x more than 1/4.
- `ROI`: preferred after a hand is tracked because it minimizes both copy and inference work.
- Return from 1/2 to 1/4 or ROI as soon as confidence stabilizes.
- Feet and legs should come from pose landmarks first. Do not add a separate foot model until pose ankle/heel/foot-index landmarks fail a defined gesture.

Hard failure signals:

- Sustained video output below 30fps.
- p95 output frame interval above about 36.7ms under normal load.
- Gesture sampling causes visible stutter.
- Gesture worker queue grows beyond 1.
- GPU frame time increases when gesture inference is enabled.

## Official Latency References

MediaPipe Hand Landmarker official benchmark:

| Device | CPU | GPU |
| --- | ---: | ---: |
| Pixel 6 | 17.12ms | 12.27ms |
| Samsung Galaxy S23 | 12.27ms | 8.79ms |
| MacBook Pro 2017 | 13.94ms | not listed |

MediaPipe Gesture Recognizer official benchmark:

| Device | CPU | GPU |
| --- | ---: | ---: |
| Pixel 6 | 16.76ms | 20.87ms |
| Samsung Galaxy S23 | 20.97ms | 19.64ms |
| MacBook Pro 2017 | 7.05ms | not listed |

Interpretation:

- Pose Landmarker should be benchmarked on the target desktop pipeline; the official model bundle uses small 224x224 detector and 256x256 landmarker inputs, but published mobile latency alone is not enough for this app.
- GPU is not guaranteed to be faster for every gesture model.
- If the main app already uses GPU heavily, CPU inference at lower cadence may produce better overall frame pacing.
- The final decision must be based on target-hardware measurements, not standalone model latency.

Sources:

- [MediaPipe Pose Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/pose_landmarker)
- [MediaPipe Hand Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/hand_landmarker)
- [MediaPipe Holistic Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/holistic_landmarker)
- [MediaPipe Gesture Recognizer](https://ai.google.dev/edge/mediapipe/solutions/vision/gesture_recognizer)
- [MoveNet MultiPose model card](https://storage.googleapis.com/movenet/MoveNet.MultiPose%20Model%20Card.pdf)

## Accuracy Risks by Interaction

### Pointer and Click

Risks:

- Camera perspective mismatch between hand position and screen coordinate.
- Jitter from fingertip landmarks.
- Accidental click if hover immediately activates.
- Occlusion when fingers pinch or close.

Mitigations:

- Use calibration transform from camera coordinates to screen coordinates.
- Smooth pointer with One Euro Filter or exponential smoothing.
- Use dwell, pinch, or fist only after target lock.
- Reject click when pointer velocity is high.
- Use UI targets around 60-96px or larger for FHD operation.

### Scroll

Risks:

- Small hand tremor creates unintended scroll.
- Scroll direction can feel inverted depending on camera mirroring.
- Open palm scroll can accidentally activate during normal pointing.

Mitigations:

- Prefer grab-scroll first.
- Add velocity deadzone.
- Require 100-200ms stable grab before scroll starts.
- Cap maximum scroll velocity.
- Make camera mirror mode explicit in coordinate mapping.

### Static Gestures

Risks:

- Fist, pinch, and palm labels can conflict with selection mechanics.
- Lighting and hand orientation affect classifier confidence.
- Built-in recognizer labels do not cover all product-specific gestures.

Mitigations:

- Treat classifier output as a signal into a state machine, not a direct action.
- Require temporal stability.
- Collect false-positive/false-negative samples from the real UI environment.
- Train custom classifier only after failure modes are known.

### Wave and Directional Gestures

Risks:

- Fast waving can blur RGB frames.
- Normal pointer movement can look like a small wave.
- Directional pointing needs stable hand orientation.

Mitigations:

- Detect wave from multiple direction changes over 0.6-1.2s.
- Require amplitude threshold and hand confidence throughout the window.
- Use cooldown after wave command.
- Use wrist-to-index or palm normal vectors for direction only when confidence is high.

## Measurement Targets

Initial targets:

- Video output cadence: sustained 30fps.
- Pose inference cadence: 8-10fps.
- Hand ROI inference cadence: 8-10fps only when pose anchor is stable.
- Maximum regular cadence: 15fps only after validation.
- Global detection input: FHD 1/4 scale by default, roughly 480x270.
- Reacquisition fallback: FHD 1/2 scale, 960x540, only when needed.
- Landmark ROI input: 224-256px if using a custom/native path.
- Queue length: 1.
- Gesture event latency: target below 120ms, acceptable below 180ms.
- Added CPU: target below 5% process CPU average on target hardware.
- Added GPU: target below 2-4ms per sampled frame if GPU inference is enabled.
- Camera stream impact: no visible stutter and no sustained FPS drop.

Escalation thresholds:

- If camera output drops frames, reduce gesture cadence before changing model.
- If GPU frame time increases, move gesture inference to CPU or lower priority.
- If false clicks occur, increase hold time and add target lock.
- If pointer feels sluggish, reduce smoothing before raising inference FPS.

## Recommended First Benchmark Matrix

Run these on target Windows hardware with the real camera pipeline active:

| Test | Cadence | Input | Runtime | Purpose |
| --- | ---: | --- | --- | --- |
| Baseline | 0fps | none | none | Camera and GPU baseline |
| Pose CPU low | 8fps | FHD 1/4, 480x270 | Pose Landmarker Lite CPU | First person/arm/foot viability test |
| Pose CPU default | 10fps | FHD 1/4, 480x270 | Pose Landmarker Lite CPU | Default global tracker |
| Pose CPU fallback | 8-10fps | FHD 1/2, 960x540 | Pose Landmarker Lite CPU | Small/distant person reacquisition |
| Pose CPU higher | 15fps | FHD 1/4, 480x270 | Pose Landmarker Lite CPU | Only if output stays 30fps |
| Multi-person prototype | 8-10fps | 256px max side | MoveNet MultiPose TFLite CPU | Current example fast mode |
| Multi-person detail | 8fps | 512px max side | MoveNet MultiPose TFLite CPU | Current example detail mode |
| Hand candidate mode | 8fps | 512px max side + wrist ROI scan | MoveNet MultiPose TFLite CPU + lightweight ROI analysis | Current example hand-shape candidate mode |
| BlazePose comparison fast | 8fps | 256px max side | pose_detection YOLOv8n + BlazePose Lite CPU | Compare 33 landmarks and up to 10 people against MoveNet fast mode |
| BlazePose comparison detail | 8fps | 512px max side | pose_detection YOLOv8n + BlazePose Lite CPU | Compare accuracy gain and sidecar duty cost at larger input |
| HandNet ROI off/on | 8fps | up to 4 x 224px wrist ROI | hand_detection full + gesture CPU | Measure incremental hand landmark/gesture cost after pose |
| Hand ROI path | 8-10fps | 224-256px wrist ROI | Hand Landmarker CPU or native ONNX handpose | Precise hand/finger gestures |
| GPU path | 8-10fps | 1/4 scale pose or hand ROI | GPU delegate/EP | Check contention |
| Command labels | 3-5fps | 1/4 scale or ROI | Gesture Recognizer | Static gestures only |

The benchmark should log camera FPS, output frame interval p50/p95/p99, frame age, preprocess time, inference time, postprocess time, dropped samples, CPU usage, GPU usage, and emitted gesture events.

## How to Measure Inference Load

Measure the gesture path at two levels.

### In-App Timing

The Flutter FFI prototype displays a rolling `Perf` line:

```text
Perf: pre 2.4ms  pose 14.8ms  hand 4.1ms  total 22.2ms  p95 28.0ms  duty 22%
```

Use this to compare detector modes under the same scene:

- Baseline: detector disabled or no sampled frames.
- `MoveNet` + `1/4`: default fast multi-person pose path.
- `MoveNet` + `1/2`: detail/reacquisition path.
- `MoveNet` + `Hand`: single MoveNet pass plus wrist-ROI hand-shape candidate refinement.
- `PoseDetect` + `1/4`: YOLOv8n + BlazePose Lite comparison path at 256px max side.
- `PoseDetect` + `1/2` or `Hand` scale: same package backend with 512px max-side input. `Hand` scale does not add the MoveNet ROI refinement on this backend.
- `HandNet` off/on: incremental cost of the hand-specific ROI detector after either pose backend.

Interpretation:

- `pre` is RGB conversion and downscale cost. Snapshot fallback also includes JPEG read/decode time.
- `pose` is backend-specific pose detector time. For MoveNet it is the single LiteRT model-pass time reported by the worker. For `pose_detection` it is elapsed time around the package detector call, including YOLOv8n, BlazePose, and OpenCV processing.
- `hand` is optional `hand_detection` ROI detector time across all processed wrist crops in that sampled frame.
- `total` is sidecar processing time for one sampled frame, including pointer handoff and worker wait. It is not direct UI blocking time after the sample has been submitted.
- `p95` catches intermittent stalls that averages hide.
- `duty` is total sidecar time divided by the configured sample interval. If duty approaches 100%, the worker cannot keep up at that cadence.

Target for this project:

- Regular interaction modes should keep p95 total well below the sampling interval.
- Keep `1/4` default duty comfortably below 50% on target hardware.
- Treat `Hand` mode and `HandNet` as optional if ROI refinement pushes p95 near the sampling interval or causes preview stutter.

### OS-Level Profiling

In-app timing cannot prove total CPU/GPU load because it does not see scheduler wait, camera driver work, compositor work, or GPU contention. Pair it with OS tools:

- macOS: Activity Monitor for quick process CPU/energy, Instruments Time Profiler for CPU call stacks, Metal System Trace when a GPU delegate or GPU imaging path is active, and `powermetrics` for coarse power/CPU residency checks.
- Windows: Task Manager for first-pass CPU/GPU engine load, Performance Monitor for process counters, Windows Performance Recorder/Analyzer for frame pacing and CPU scheduling, and GPUView when GPU contention is suspected.

Run benchmarks in profile or release mode. Debug Flutter builds can distort both inference and UI frame timing.
