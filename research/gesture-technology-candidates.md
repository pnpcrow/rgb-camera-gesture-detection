# Gesture Technology Candidates

This document compares candidate technologies for low-overhead RGB-camera gesture recognition.

## Requirements Interpreted

Target interactions:

1. Select or click screen buttons/objects using hand and arm movement.
2. Scroll when several objects are arranged in a scrollable area.
3. Trigger specific commands through gestures such as open palm, pointing, waving, and directional indication.

Runtime constraints:

- Input video stream must stay intact.
- Gesture processing should tap occasional frames from the stream.
- Video output must stay around 30fps even while gesture frames are routed.
- Existing GPU load is expected to be high, so gesture recognition must avoid continuous heavy GPU inference.
- FHD UI precision is required, but pixel-level precision is unnecessary.
- Gesture input should use FHD 1/4 scale, FHD 1/2 fallback, or hand ROI crops rather than full FHD.

## P0: MediaPipe Pose Landmarker Lite + Hand Landmarker ROI + Custom State Machine

References:

- [MediaPipe Pose Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/pose_landmarker)
- [MediaPipe Hand Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/hand_landmarker)

What it provides:

- Pose Landmarker detects human body landmarks in images/video/live feeds.
- It outputs normalized image coordinates and world coordinates.
- Its model bundle has a pose detector and a pose landmarker.
- The pose model outputs 33 3D landmarks, including shoulder, elbow, wrist, hip, knee, ankle, heel, and foot index landmarks.
- Hand Landmarker then refines wrist-driven hand ROIs into 21 hand landmarks per hand.

Why it is now the recommended first path:

- The luminance/motion FFI demo does not reliably find people.
- Hand-only detection does not give stable arm, body, foot, or left/right semantics.
- Pose-first tracking gives the person anchor and limb landmarks needed to decide where hand inference should run.
- Hand inference can be conditional and ROI-only, protecting the 30fps video path.

Expected load in this project:

- Pose Landmarker Lite at 8-10fps on FHD 1/4 input should be the default global person tracker.
- Hand Landmarker should run only on wrist ROIs when pose tracking is stable.
- Foot and leg gestures should use pose landmarks directly first.
- 1/2 scale is a fallback for small/distant people or low pose confidence.

Recommended settings:

- Pose `running_mode`: `VIDEO` or `LIVE_STREAM`.
- Pose `num_poses`: `1` initially.
- Pose `output_segmentation_masks`: `false`.
- Pose confidence thresholds: start at 0.5-0.7.
- Hand `num_hands`: `1` initially, enable 2 only if needed.
- Gesture classifier: low-rate or gated only.

## P1: MediaPipe Hand Landmarker + Custom State Machine

References:

- [MediaPipe Hand Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/hand_landmarker)
- [MediaPipe GitHub repository](https://github.com/google-ai-edge/mediapipe)

What it provides:

- 21 hand landmarks per detected hand.
- Handedness.
- Image-space landmarks and world-space landmarks.
- Detection/tracking modes for image, video, and live stream.

Why it is no longer the first path by itself:

- UI gesture control needs stable landmarks more than a high-level gesture label.
- Pointing, hover, pinch, grab, scroll, and wave can be derived from landmark geometry and temporal motion.
- Tracking mode avoids running the palm detector on every frame when the hand is already tracked.
- However, it does not track feet and does not provide full arm/body context. Use it after pose has identified wrist ROIs.
- Official benchmark for Hand Landmarker reports:
  - Pixel 6 CPU: 17.12ms
  - Pixel 6 GPU: 12.27ms
  - Samsung Galaxy S23 CPU: 12.27ms
  - Samsung Galaxy S23 GPU: 8.79ms
  - MacBook Pro 2017 CPU: 13.94ms

Expected load in this project:

- With `num_hands=1`, FHD 1/4 scale default input, and 8-10fps default sampling, average CPU/GPU cost should be much lower than full-rate processing.
- 15fps sampling should be treated as an upper bound that requires measured 30fps video output stability.
- CPU inference may be preferable initially if the production GPU is already saturated.
- GPU inference should be tested only if it lowers end-to-end latency without increasing contention or frame-copy cost.

Strengths:

- Best match for pointer-like UI interaction.
- Robust to typical RGB background changes compared with classical CV.
- Enables both static and dynamic gestures through the same data.
- Works with reduced-resolution input.

Weaknesses:

- Desktop C++/Windows packaging may require more integration work than Python or mobile examples.
- Built-in output is landmarks, not final UI events; custom state machine is required.
- Requires smoothing and temporal filtering for usable UI input.

Recommended settings:

- `num_hands=1` initially.
- `min_hand_detection_confidence`: start at 0.5-0.7.
- `min_hand_presence_confidence`: start at 0.5-0.7.
- `min_tracking_confidence`: start at 0.5-0.7.
- Inference rate: 8-10fps default, 15fps maximum only after output-frame stability is verified.
- Input: FHD 1/4 scale for default detection, FHD 1/2 scale fallback for low-confidence reacquisition, ROI crop around tracked hand when possible.

30fps impact:

- Best first model choice under the 30fps constraint because the high-level UI actions can be derived from landmarks without running an extra gesture classifier.
- The model must run outside the video output/capture thread, with a latest-only queue.
- The UI layer can interpolate or smooth pointer output at display rate using the latest landmarks; inference itself does not need to run at 30fps.
- 1/4 scale should be the normal global-search input; 1/2 scale should be temporary because it costs 4x more pixels than 1/4.

## P1: MediaPipe Holistic Landmarker

References:

- [MediaPipe Holistic Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/holistic_landmarker)
- [MediaPipe Holistic legacy pipeline notes](https://github.com/google-ai-edge/mediapipe/blob/master/docs/solutions/holistic.md)

What it provides:

- Combined pose, face, and hand landmarks.
- 543 total landmarks in the current task guide: 33 pose, 468 face, and 21 per hand.
- Useful to validate body + hand gesture semantics quickly.

Strengths:

- Solves person anchor and hands in one conceptual pipeline.
- Helps avoid left/right body-part swaps because pose is used as context.
- Good for a prototype where integration speed is more important than minimal compute.

Weaknesses:

- Face landmarks are extra work for this project if face gestures are not needed.
- It is heavier than pose + conditional hand ROI for the requested hand/arm/foot gestures.

Recommended use:

- Use as a validation prototype or reference behavior.
- For production, prefer pose + hands without face if possible.

## P2: MediaPipe Gesture Recognizer

References:

- [MediaPipe Gesture Recognizer](https://ai.google.dev/edge/mediapipe/solutions/vision/gesture_recognizer)
- [Gesture Recognizer customization](https://ai.google.dev/edge/mediapipe/solutions/customization/gesture_recognizer)

What it provides:

- Hand landmarks.
- World landmarks.
- Handedness.
- Gesture category output.
- Built-in gestures:
  - `Closed_Fist`
  - `Open_Palm`
  - `Pointing_Up`
  - `Thumb_Down`
  - `Thumb_Up`
  - `Victory`
  - `ILoveYou`
  - `None`

Official benchmark:

- Pixel 6 CPU: 16.76ms
- Pixel 6 GPU: 20.87ms
- Samsung Galaxy S23 CPU: 20.97ms
- Samsung Galaxy S23 GPU: 19.64ms
- MacBook Pro 2017 CPU: 7.05ms

Important observation:

- Gesture Recognizer GPU is not always faster in the official numbers. On Pixel 6, GPU latency is higher than CPU latency for the recognizer. This supports measuring CPU first in this project instead of assuming GPU is better.

Strengths:

- Fast route to palm/fist/pointing/thumb gestures.
- Custom static gestures can be trained through Model Maker and exported as `.task`.
- Good prototype for command gestures.

Weaknesses:

- Built-in gestures do not directly implement click, scroll, or object selection.
- Dynamic gestures such as wave or scroll still require temporal logic.
- Adds classifier work on top of landmark detection.
- Desktop integration has the same MediaPipe packaging questions as Hand Landmarker.

Recommended use:

- Use as a prototype or secondary label source.
- Prefer Hand Landmarker for the core pointer/scroll engine.
- Add custom Gesture Recognizer only after collecting project-specific examples and failure cases.
- Under a hard 30fps output requirement, do not run Gesture Recognizer as the normal per-sample path.
- Run it only at 3-5fps, or only when the landmark state machine has detected a stable candidate command gesture.

## P1: OpenCV Zoo Hand Pose ONNX + ONNX Runtime

References:

- [OpenCV Zoo repository](https://github.com/opencv/opencv_zoo)
- [OpenCV Zoo handpose estimation MediaPipe ONNX models](https://huggingface.co/opencv/opencv_zoo/tree/main/models/handpose_estimation_mediapipe)
- [ONNX Runtime I/O Binding](https://onnxruntime.ai/docs/performance/tune-performance/iobinding.html)
- [ONNX Runtime OpenVINO Execution Provider](https://onnxruntime.ai/docs/execution-providers/OpenVINO-ExecutionProvider.html)
- [Microsoft Windows AI APIs](https://learn.microsoft.com/en-us/windows/ai/apis/)

Available model artifacts from OpenCV Zoo:

- `palm_detection_mediapipe_2023feb.onnx`: 3.91MB
- `palm_detection_mediapipe_2023feb_int8bq.onnx`: 1.16MB
- `handpose_estimation_mediapipe_2023feb.onnx`: 4.1MB
- `handpose_estimation_mediapipe_2023feb_int8bq.onnx`: 1.17MB

What it provides:

- MediaPipe-style palm detector and hand pose model in ONNX form.
- C++/OpenCV-friendly building blocks.
- ONNX Runtime can target CPU, DirectML, OpenVINO, and other execution providers depending on deployment.

Strengths:

- Strong fit for Windows-native plugin integration.
- Small model sizes.
- More control over memory, batching, frame sampling, postprocessing, and execution provider.
- ONNX Runtime I/O Binding can avoid unnecessary CPU/GPU copies by binding input/output memory to specific devices.
- DirectML/Windows AI and OpenVINO paths can fit Windows hardware acceleration strategies.

Weaknesses:

- More implementation work than MediaPipe Tasks.
- Need to implement or port preprocessing, decode/postprocess, ROI tracking, landmark smoothing, and gesture state logic.
- Need to validate accuracy against MediaPipe Tasks.
- DirectML/OpenVINO provider performance depends on target hardware and model operators.

Expected load:

- The model sizes are small enough for low-frequency inference.
- At 8-10fps with FHD 1/4 scale detection and ROI landmark inference, load should be manageable.
- At 15fps, require explicit validation that video output remains stable at 30fps.
- The critical risk is not model size but data movement: FHD BGRA CPU copies and GPU readbacks can dominate if not controlled.

Recommended use:

- Use after P0 prototype validates interaction design.
- Use for production if Windows-only native integration and low-copy control are more important than cross-platform simplicity.

## P2: HaGRID and Dynamic Gesture Repositories

References:

- [HaGRID dataset](https://github.com/hukenovs/hagrid)
- [dynamic_gestures](https://github.com/ai-forever/dynamic_gestures)

HaGRID:

- Full name: HAnd Gesture Recognition Image Dataset.
- 552,992 FullHD images.
- 34,730 subjects.
- 18 gesture classes.

dynamic_gestures:

- Supports HaGRID v2 dynamic gesture recognition workflows.
- Pipeline is landmark-oriented: images to landmarks to gestures.
- Includes preprocessing, training, evaluation, and inference references.
- Uses ONNX Runtime in its dependency set.

Strengths:

- Useful for building project-specific static and dynamic gesture classifiers.
- FullHD data is relevant to the target UI/camera scale.
- Good evaluation source for gestures beyond MediaPipe's built-ins.

Weaknesses:

- Dataset/training work does not automatically solve UI pointer, click, and scroll interaction.
- Training and validation require a clear gesture taxonomy and real environment samples.
- Runtime model choice still has to be optimized.

Recommended use:

- Use after an initial rule-based landmark state machine exposes repeated failure cases.
- Use for custom gesture labels where geometry rules become brittle.
- Use as evaluation data, not necessarily as the first runtime dependency.

## P3: Traditional OpenCV

Potential methods:

- Skin segmentation.
- Background subtraction.
- Contour detection.
- Optical flow.
- Template matching.
- Motion energy over hand ROI.

Strengths:

- Low model dependency.
- Can be very fast in controlled environments.
- Useful as a helper once the hand ROI is known.

Weaknesses:

- Poor robustness across lighting, skin tones, sleeves, backgrounds, camera exposure, and motion blur.
- High tuning cost.
- Hard to distinguish hand posture reliably without landmarks or a trained model.
- False positives are risky for UI control.

Recommended use:

- Use optical flow or motion energy as a helper for wave/scroll dynamics after landmark tracking has identified the hand ROI.
- Avoid using classical CV as the primary detector unless the deployment environment is highly controlled.

## Lower-Priority or Avoid-First Options

Avoid as first implementation:

- Large object-detection models running every frame.
- Heavy full-body pose models running every frame.
- High-FPS gesture recognition.
- GPU-only designs that require readback or compete with the main imaging pipeline.
- End-to-end gesture classifiers that output labels but cannot produce pointer coordinates.

These approaches can work, but they do not match the stated priority: low system load while keeping the original camera stream intact.

## Candidate Decision

Recommended sequence:

1. Implement MediaPipe Pose Landmarker Lite prototype with 8-10fps sampling, `num_poses=1`, and body skeleton overlay.
2. Add Hand Landmarker only on wrist-driven ROI after pose landmarks are stable.
3. Measure latency, CPU, GPU, frame drops, false positives, pose stability, hand stability, and UI success rate.
4. Add Gesture Recognizer labels only where static command gestures need classifier support, and keep it low-rate or gated.
5. If Windows production integration requires lower copy overhead, port the successful behavior to a native ONNX Runtime pose + hand pipeline.
6. Use HaGRID/dynamic_gestures to train or validate project-specific gestures after collecting failure cases.
