# Research Artifact Inventory

Last checked: 2026-04-28

This file tracks where research artifacts are stored so future work does not depend on temporary directories.

## Current Research Directory

All written research notes are stored under `research/`.

| File | Purpose |
| --- | --- |
| [SUMMARY.md](SUMMARY.md) | Entry point, conclusions, priority table, quick search keywords. |
| [camera-stream-reference.md](camera-stream-reference.md) | Analysis of `dob-world/livestyler-frame-server` `feature/webrtc-like` camera capture structure. |
| [gesture-technology-candidates.md](gesture-technology-candidates.md) | Candidate technology comparison and priority decision. |
| [open-source-resources.md](open-source-resources.md) | Official docs, repositories, datasets, and reference URLs. |
| [implementation-plan.md](implementation-plan.md) | Phased implementation plan, state machine, routing policy. |
| [system-load-and-accuracy-notes.md](system-load-and-accuracy-notes.md) | Frame scale/copy-cost estimates, 30fps constraints, benchmark matrix. |
| [body-part-tracking-plan.md](body-part-tracking-plan.md) | Pose-first person/hand/arm/foot tracking update after the routing demo limitation was identified. |
| [flutter-ffi-movenet-prototype.md](flutter-ffi-movenet-prototype.md) | Implementation record for the Flutter + flutter_litert MoveNet MultiPose prototype, worker isolate, and pointer-based sample handoff. |
| [research-artifact-inventory.md](research-artifact-inventory.md) | This inventory. |

## Temporary Artifact Check

Temporary checkout found and processed:

- Path: `/private/tmp/livestyler-frame-server-webrtc-like`
- Size: about 452MB
- Repository: `https://github.com/dob-world/livestyler-frame-server.git`
- Branch: `feature/webrtc-like`
- Commit: `c5f89451a4d1156e06c9d8993b857e729bc967e6`
- Author: Ronan
- Commit date: `2026-04-27T15:25:00+09:00`
- Subject: `docs(handoff): record Phase Latency-B completion across both cycles`
- Working tree status at check time: clean

Disposition:

- The full checkout was not vendored into `research/` because it contains large source, model, asset, and binary files unrelated to the gesture investigation.
- The relevant findings from that checkout have been moved into [camera-stream-reference.md](camera-stream-reference.md).
- Stable GitHub URLs and line anchors are used in [camera-stream-reference.md](camera-stream-reference.md), so the research is reproducible without keeping the temporary checkout.
- The temporary checkout was removed after this inventory and the research documents were written.

No other temporary gesture/MediaPipe/HaGRID/livestyler research notes were found under `/private/tmp` during the check.

## Reproduce the Reference Checkout

Use this only when source-level inspection is needed again.

```bash
git clone --depth 1 --branch feature/webrtc-like \
  https://github.com/dob-world/livestyler-frame-server.git \
  /tmp/livestyler-frame-server-webrtc-like

git -C /tmp/livestyler-frame-server-webrtc-like log -1 \
  --format='%H%n%an%n%aI%n%s'
```

Expected commit:

```text
c5f89451a4d1156e06c9d8993b857e729bc967e6
Ronan
2026-04-27T15:25:00+09:00
docs(handoff): record Phase Latency-B completion across both cycles
```

## Source-to-Research Mapping

| Source or temporary material | Research location |
| --- | --- |
| Windows MF/DirectShow capture implementation in `camera_gpu_pipeline_plugin.cpp` | [camera-stream-reference.md](camera-stream-reference.md) |
| Dart FFI and isolate capture flow in `camera_gpu_pipeline.dart` / `camera_isolate.dart` | [camera-stream-reference.md](camera-stream-reference.md) |
| MediaPipe Pose Landmarker docs and body landmark list | [body-part-tracking-plan.md](body-part-tracking-plan.md), [gesture-technology-candidates.md](gesture-technology-candidates.md), [open-source-resources.md](open-source-resources.md) |
| MediaPipe Hand Landmarker docs and benchmark | [gesture-technology-candidates.md](gesture-technology-candidates.md), [system-load-and-accuracy-notes.md](system-load-and-accuracy-notes.md) |
| MediaPipe Holistic Landmarker docs | [body-part-tracking-plan.md](body-part-tracking-plan.md), [gesture-technology-candidates.md](gesture-technology-candidates.md), [open-source-resources.md](open-source-resources.md) |
| MoveNet MultiPose model card and TFLite prototype | [flutter-ffi-movenet-prototype.md](flutter-ffi-movenet-prototype.md), [body-part-tracking-plan.md](body-part-tracking-plan.md), [../examples/flutter_ffi_camera_gesture/README.md](../examples/flutter_ffi_camera_gesture/README.md) |
| MediaPipe Gesture Recognizer docs and benchmark | [gesture-technology-candidates.md](gesture-technology-candidates.md), [open-source-resources.md](open-source-resources.md) |
| OpenCV Zoo handpose ONNX model resources | [gesture-technology-candidates.md](gesture-technology-candidates.md), [open-source-resources.md](open-source-resources.md) |
| ONNX Runtime I/O Binding and OpenVINO EP docs | [gesture-technology-candidates.md](gesture-technology-candidates.md), [open-source-resources.md](open-source-resources.md) |
| HaGRID and dynamic gesture repositories | [gesture-technology-candidates.md](gesture-technology-candidates.md), [open-source-resources.md](open-source-resources.md) |
| 30fps passthrough and sidecar scaling policy | [implementation-plan.md](implementation-plan.md), [system-load-and-accuracy-notes.md](system-load-and-accuracy-notes.md) |
| Flutter FFI luminance/motion detector limitation | [body-part-tracking-plan.md](body-part-tracking-plan.md), [../examples/flutter_ffi_camera_gesture/README.md](../examples/flutter_ffi_camera_gesture/README.md) |

## Cleanup Note

No unique research content should remain in the temporary checkout. It was a disposable source cache, and it has been removed. Recreate it with the command above if source-level inspection is needed again.
