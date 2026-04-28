# RGB Camera Gesture Detection

This repository collects research and executable examples for low-overhead RGB-camera gesture detection.

The current Flutter FFI example includes selectable pose backends for comparing runtime load and accuracy under the same camera sidecar path:

- MoveNet MultiPose Lightning through `flutter_litert`: one worker-isolate model pass, up to 6 people, 17 body keypoints, native-pointer sidecar RGB handoff.
- `pose_detection` 3.0.0: YOLOv8n person boxes plus BlazePose Lite landmarks, up to 10 people, 33 body landmarks, OpenCV/BGR input path.
- Optional `hand_detection` 3.0.0 ROI pass: up to 4 wrist ROIs per sampled frame, 21 hand landmarks, built-in static gesture labels.

The app also has a `Hand` scale mode for wrist-ROI hand-shape candidates on the MoveNet backend and displays rolling sidecar load metrics for preprocessing, pose inference, hand inference, total processing time, p95, and sampling duty. For final hand/foot gestures, the research still recommends a pose-first landmark pipeline: body anchors first, then hand-specific models only on wrist-driven ROIs.

## Research

Start with [research/SUMMARY.md](research/SUMMARY.md).

## Examples

- [examples/flutter_ffi_camera_gesture](examples/flutter_ffi_camera_gesture): Flutter + FFI desktop example for camera selection, realtime preview, sampled MoveNet or `pose_detection` pose detection, optional `hand_detection` ROI landmarks/gestures, multi-person skeleton overlay, and wrist hand-ROI rendering.
