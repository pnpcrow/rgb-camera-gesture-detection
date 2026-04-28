# Open Source Resources and Reference URLs

This document lists public resources relevant to RGB camera gesture detection.

## Official Runtime and Model Resources

### MediaPipe Hand Landmarker

- URL: [https://ai.google.dev/edge/mediapipe/solutions/vision/hand_landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/hand_landmarker)
- Type: Official Google AI Edge documentation.
- Use: Primary candidate for hand landmarks.
- Notes:
  - Detects hand landmarks in image, video, and live stream modes.
  - Returns image-space landmarks, world landmarks, and handedness.
  - Uses tracking in video/live modes to avoid running palm detection on every frame.
  - Relevant options include `num_hands`, `min_hand_detection_confidence`, `min_hand_presence_confidence`, and `min_tracking_confidence`.

### MediaPipe Pose Landmarker

- URL: [https://ai.google.dev/edge/mediapipe/solutions/vision/pose_landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/pose_landmarker)
- Type: Official Google AI Edge documentation.
- Use: Primary person, arm, leg, and foot anchor model.
- Notes:
  - Detects human body landmarks in images, decoded video frames, and live video feeds.
  - Outputs pose landmarks in normalized image coordinates and world coordinates.
  - Pose model outputs 33 3D body landmarks, including shoulders, elbows, wrists, knees, ankles, heels, and foot index landmarks.
  - Model bundle includes a pose detector and pose landmarker.
  - Official model input shapes are small: pose detector 224x224x3 and pose landmarker 256x256x3.

### MediaPipe Holistic Landmarker

- URL: [https://ai.google.dev/edge/mediapipe/solutions/vision/holistic_landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/holistic_landmarker)
- Type: Official Google AI Edge documentation.
- Use: Prototype body + hands together.
- Notes:
  - Combines pose, face, and hand landmarkers.
  - Outputs 543 landmarks: 33 pose, 468 face, and 21 per hand.
  - Useful for validating full-body gestures, but face landmarks are probably unnecessary runtime cost for this project.

### MoveNet MultiPose Lightning

- URL: [https://storage.googleapis.com/movenet/MoveNet.MultiPose%20Model%20Card.pdf](https://storage.googleapis.com/movenet/MoveNet.MultiPose%20Model%20Card.pdf)
- Kaggle/TF Hub handle: [google/movenet/tfLite/multipose-lightning-tflite-float16/1](https://www.kaggle.com/models/google/movenet/tfLite/multipose-lightning-tflite-float16/1)
- Type: Official TensorFlow model card and Google-published model asset.
- Use: Current Flutter FFI example prototype for multi-person body pose.
- Notes:
  - Detects up to 6 people simultaneously.
  - TF Lite input is `uint8` RGB with dynamic `1xHxWx3` shape.
  - Height and width must be multiples of 32.
  - Recommended input uses the larger image side near 256px.
  - Output shape is `[1, 6, 56]`.
  - Outputs 17 COCO-style body keypoints per person.
  - Does not output fingers, palm shape, heels, or foot-index landmarks.
  - Latest public TFLite MultiPose Lightning float16 version checked on 2026-04-28 is version `1`; version `2` returned 404.
  - Current repository asset SHA-256: `d4489f89e6bd6777a8b9a1a16189832131f84ff90d82fae729e670b84d7948dd`.

### flutter_litert

- URL: [https://pub.dev/packages/flutter_litert](https://pub.dev/packages/flutter_litert)
- Type: Flutter package.
- Use: LiteRT-aligned Flutter inference package.
- Notes:
  - Replaces `tflite_flutter` in the example app.
  - The package keeps the `tflite_flutter`-style `Interpreter` API.
  - The package bundles native runtime libraries automatically on supported platforms.
  - Pub.dev latest stable checked on 2026-04-28: `2.4.0`.
  - The package metadata states it is for LiteRT, formerly TensorFlow Lite.

### pose_detection

- URL: [https://pub.dev/packages/pose_detection](https://pub.dev/packages/pose_detection)
- API docs: [https://pub.dev/documentation/pose_detection/latest/](https://pub.dev/documentation/pose_detection/latest/)
- Type: Flutter package.
- Use: Current example comparison backend against MoveNet MultiPose.
- Notes:
  - Pub.dev latest stable checked on 2026-04-28: `3.0.0`.
  - Uses a two-stage pipeline: YOLOv8n person detector plus BlazePose landmarks.
  - Supports `PoseLandmarkModel.lite`, `full`, and `heavy`; the example uses `lite`.
  - Returns 33 body landmarks per person.
  - Runs detector work in a background isolate.
  - Depends on `flutter_litert` and `opencv_dart`.
  - The example feeds it a downscaled BGR sidecar sample and uses it to compare cost/accuracy against MoveNet's 17-keypoint output.

### hand_detection

- URL: [https://pub.dev/packages/hand_detection](https://pub.dev/packages/hand_detection)
- API docs: [https://pub.dev/documentation/hand_detection/latest/](https://pub.dev/documentation/hand_detection/latest/)
- Type: Flutter package.
- Use: Current example optional hand ROI landmark/gesture backend.
- Notes:
  - Pub.dev latest stable checked on 2026-04-28: `3.0.0`.
  - Uses MediaPipe-style palm detection, hand landmark extraction, and optional gesture recognition.
  - Outputs 21 hand landmarks per detected hand.
  - Built-in gesture classifier labels: closed fist, open palm, pointing up, thumb down, thumb up, victory, I-love-you, unknown.
  - Runs inference in a background isolate.
  - Depends on `flutter_litert` and `opencv_dart`.
  - The example runs it only on pose-derived wrist ROI crops, capped at 4 ROIs per sampled frame and disabled by default.

### LiteRT

- URL: [https://ai.google.dev/edge/litert/overview](https://ai.google.dev/edge/litert/overview)
- Type: Official Google AI Edge documentation.
- Use: Official runtime direction for on-device ML.
- Notes:
  - Google describes LiteRT as its on-device framework for high-performance edge deployment.
  - The LiteRT 2.x `CompiledModel` API is recommended for new high-performance integrations, while the Interpreter API remains available for compatibility.
  - The current Flutter prototype still uses the Interpreter-style API because `flutter_litert` is a drop-in replacement for the previous package.

### MediaPipe Gesture Recognizer

- URL: [https://ai.google.dev/edge/mediapipe/solutions/vision/gesture_recognizer](https://ai.google.dev/edge/mediapipe/solutions/vision/gesture_recognizer)
- Type: Official Google AI Edge documentation.
- Use: Static gesture recognizer and baseline prototype.
- Notes:
  - Built-in gestures include closed fist, open palm, pointing up, thumbs up/down, victory, and I-love-you.
  - Returns gesture categories, landmarks, world landmarks, and handedness.
  - Uses tracking in video/live modes.

### MediaPipe Gesture Recognizer Customization

- URL: [https://ai.google.dev/edge/mediapipe/solutions/customization/gesture_recognizer](https://ai.google.dev/edge/mediapipe/solutions/customization/gesture_recognizer)
- Type: Official Google AI Edge documentation.
- Use: Custom static gesture training.
- Notes:
  - Uses Model Maker to customize a canned gesture recognizer.
  - Exports a `.task` model bundle.
  - Needs images per gesture with variation in angle, scale, lighting, and background.

### MediaPipe Repository

- URL: [https://github.com/google-ai-edge/mediapipe](https://github.com/google-ai-edge/mediapipe)
- Type: Open-source repository.
- Use: Source/build reference for MediaPipe Tasks and solutions.
- Notes:
  - Provides cross-platform AI/ML solutions for common on-device tasks.
  - Useful if a native desktop build or deeper integration is needed.

### OpenCV Zoo

- URL: [https://github.com/opencv/opencv_zoo](https://github.com/opencv/opencv_zoo)
- Type: Open-source model zoo.
- Use: ONNX model and demo source reference.
- Notes:
  - Contains DNN models and demos intended for real-world problems.

### OpenCV Zoo Hand Pose MediaPipe Models

- URL: [https://huggingface.co/opencv/opencv_zoo/tree/main/models/handpose_estimation_mediapipe](https://huggingface.co/opencv/opencv_zoo/tree/main/models/handpose_estimation_mediapipe)
- Type: Public ONNX model artifacts.
- Use: Windows-native ONNX Runtime/OpenCV path.
- Artifacts:
  - `palm_detection_mediapipe_2023feb.onnx`: 3.91MB
  - `palm_detection_mediapipe_2023feb_int8bq.onnx`: 1.16MB
  - `handpose_estimation_mediapipe_2023feb.onnx`: 4.1MB
  - `handpose_estimation_mediapipe_2023feb_int8bq.onnx`: 1.17MB

### ONNX Runtime I/O Binding

- URL: [https://onnxruntime.ai/docs/performance/tune-performance/iobinding.html](https://onnxruntime.ai/docs/performance/tune-performance/iobinding.html)
- Type: Official ONNX Runtime documentation.
- Use: Avoiding unnecessary CPU/GPU copies.
- Notes:
  - Lets callers bind inputs and outputs to specific devices.
  - By default, ONNX Runtime may copy outputs back to CPU.
  - Important for a Windows pipeline where GPU contention and readback costs matter.

### ONNX Runtime OpenVINO Execution Provider

- URL: [https://onnxruntime.ai/docs/execution-providers/OpenVINO-ExecutionProvider.html](https://onnxruntime.ai/docs/execution-providers/OpenVINO-ExecutionProvider.html)
- Type: Official ONNX Runtime documentation.
- Use: Intel CPU/GPU/VPU acceleration path.
- Notes:
  - Useful if target hardware includes Intel GPUs or OpenVINO-supported accelerators.

### Microsoft Windows AI APIs

- URL: [https://learn.microsoft.com/en-us/windows/ai/apis/](https://learn.microsoft.com/en-us/windows/ai/apis/)
- Type: Official Microsoft documentation.
- Use: Windows AI, WinML, ONNX Runtime, DirectML integration context.
- Notes:
  - Relevant to a Windows-native production implementation.

## Dataset and Training Resources

### HaGRID

- URL: [https://github.com/hukenovs/hagrid](https://github.com/hukenovs/hagrid)
- Type: Open-source dataset repository.
- Use: Static gesture training/evaluation.
- Facts:
  - 552,992 FullHD images.
  - 34,730 subjects.
  - 18 gesture classes.
- Notes:
  - Useful because the images are FullHD, matching the target interaction environment better than small cropped datasets.

### dynamic_gestures

- URL: [https://github.com/ai-forever/dynamic_gestures](https://github.com/ai-forever/dynamic_gestures)
- Type: Open-source dynamic gesture repository.
- Use: Dynamic gesture training/evaluation reference.
- Notes:
  - Based on HaGRID v2 dynamic gestures.
  - Inference pipeline is landmark-oriented.
  - Useful for wave-like or temporal gesture classification after the basic interaction engine is validated.

## Example and Prototype Repositories

### hand-gesture-recognition-using-mediapipe

- URL: [https://github.com/Kazuhito00/hand-gesture-recognition-using-mediapipe](https://github.com/Kazuhito00/hand-gesture-recognition-using-mediapipe)
- Type: Python example repository.
- Use: Landmark feature extraction, keypoint classifier, point-history classifier reference.
- Notes:
  - Useful for understanding simple classifier design on top of MediaPipe landmarks.
  - Not a direct production dependency for a Windows-native app.

### hand-gesture-recognition-mediapipe

- URL: [https://github.com/kinivi/hand-gesture-recognition-mediapipe](https://github.com/kinivi/hand-gesture-recognition-mediapipe)
- Type: Python example repository.
- Use: Similar landmark-based gesture classifier reference.
- Notes:
  - Useful for prototyping static and temporal classifiers.
  - Treat as reference code, not core production architecture.

## Project-Specific Reference

### livestyler-frame-server feature/webrtc-like

- Repository: [https://github.com/dob-world/livestyler-frame-server](https://github.com/dob-world/livestyler-frame-server)
- Branch: `origin/feature/webrtc-like`
- Commit: [c5f89451a4d1156e06c9d8993b857e729bc967e6](https://github.com/dob-world/livestyler-frame-server/tree/c5f89451a4d1156e06c9d8993b857e729bc967e6)
- Use: Windows MF/DirectShow camera capture stream reference.
- Local analysis: [camera-stream-reference.md](camera-stream-reference.md)

## Resource Use Policy for This Project

- Use official docs for runtime API decisions.
- Use open-source repos for implementation patterns, model artifacts, and test data.
- Do not assume benchmark numbers transfer directly to the final app; measure on the target Windows hardware.
- Prefer compact landmark/event transfer over raw frame transfer after initial prototyping.
