# Camera Stream Reference: livestyler-frame-server feature/webrtc-like

Reference repository:

- Repository: [dob-world/livestyler-frame-server](https://github.com/dob-world/livestyler-frame-server)
- Branch inspected: `origin/feature/webrtc-like`
- Commit inspected: [`c5f89451a4d1156e06c9d8993b857e729bc967e6`](https://github.com/dob-world/livestyler-frame-server/tree/c5f89451a4d1156e06c9d8993b857e729bc967e6)
- Commit date: 2026-04-27

## Relevant Files

- [`camera_gpu_pipeline_plugin.cpp`](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/plugins/camera_gpu_pipeline/camera_gpu_pipeline/windows/camera_gpu_pipeline_plugin.cpp): Windows native camera capture and pipeline plugin.
- [`camera_gpu_pipeline.dart`](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/plugins/camera_gpu_pipeline/camera_gpu_pipeline/lib/camera_gpu_pipeline.dart): Dart FFI binding for capture pointer and camera API.
- [`camera_isolate.dart`](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/lib/studio/stream/camera_isolate.dart): Flutter isolate worker that owns camera open/capture and transfers frames.

## Capture Stack Findings

The branch implements a custom `camera_gpu_pipeline` plugin and moves camera capture away from `flutter_webrtc`. On Windows, the plugin uses Media Foundation first and DirectShow as a fallback/source option.

### Media Foundation Path

Reference lines:

- [Camera capture section and interfaces](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/plugins/camera_gpu_pipeline/camera_gpu_pipeline/windows/camera_gpu_pipeline_plugin.cpp#L1222-L1285)
- [Media Foundation source reader setup and media type scoring](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/plugins/camera_gpu_pipeline/camera_gpu_pipeline/windows/camera_gpu_pipeline_plugin.cpp#L1325-L1415)
- [Frame capture and BGRA conversion](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/plugins/camera_gpu_pipeline/camera_gpu_pipeline/windows/camera_gpu_pipeline_plugin.cpp#L1595-L1715)

Observed behavior:

- The capture output format is normalized to BGRA.
- The native capture path uses `IMFSourceReader`.
- It enables Media Foundation video processing.
- It enumerates native media types before setting the current type.
- It scores media types by pixel format, area, and FPS.
- It prefers common camera formats such as NV12/YUY2/MJPG and converts NV12/YUY2 to BGRA through libyuv.
- The processing order documented in the capture section is color conversion, downscale, rotate, mirror.

Implication for gesture detection:

- A gesture tap can reuse the same capture output, but copying full BGRA FHD frames into a high-level runtime for every frame would be too expensive.
- Prefer a native gesture tap before the Dart heap copy, or derive a downscaled/ROI buffer in native code before forwarding to the gesture worker.

### DirectShow Path

Reference lines:

- [DirectShow capture class and callback threading notes](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/plugins/camera_gpu_pipeline/camera_gpu_pipeline/windows/camera_gpu_pipeline_plugin.cpp#L1943-L2018)
- [Graph build, SampleGrabber, NullRenderer, and no reference clock](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/plugins/camera_gpu_pipeline/camera_gpu_pipeline/windows/camera_gpu_pipeline_plugin.cpp#L2329-L2665)

Observed behavior:

- The DirectShow path uses `IGraphBuilder`, `ISampleGrabber`, `ISampleGrabberCB`, and a `NullRenderer`.
- It runs capture callbacks on a dedicated MTA thread because Flutter's main thread is STA and can block callbacks.
- It keeps the latest frame through a mutex-protected callback buffer.
- It disables SampleGrabber internal buffering with `SetBufferSamples(FALSE)`.
- It manually connects pins rather than using `RenderStream`.
- It removes the reference clock via `IMediaFilter::SetSyncSource(NULL)` to avoid virtual camera stalls.

Implication for gesture detection:

- The same dedicated-thread pattern is appropriate for gesture inference.
- Gesture processing should not run inside the DirectShow callback. The callback should only publish the latest buffer or copy a bounded, downscaled sample.
- The reference-clock removal and latest-frame pattern are important when the camera source is a virtual camera or has irregular timing.

### Camera Manager

Reference lines:

- [Device enumeration and open/capture routing](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/plugins/camera_gpu_pipeline/camera_gpu_pipeline/windows/camera_gpu_pipeline_plugin.cpp#L2905-L3030)

Observed behavior:

- The camera manager enumerates both Media Foundation and DirectShow devices.
- `openCamera` routes to the selected source type.
- `captureFrame` is polymorphic across capture backends.

Implication:

- Add the gesture sampling hook after `captureFrame` returns a normalized frame, or inside each backend just after conversion/downscale if a lower-copy path is needed.
- A backend-neutral interface such as `trySampleGestureFrame(frame, timestamp)` keeps the gesture path independent from MF/DS details.

## Dart/Isolate Findings

Reference lines:

- [FFI capture pointer and camera API](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/plugins/camera_gpu_pipeline/camera_gpu_pipeline/lib/camera_gpu_pipeline.dart#L170-L335)
- [Capture worker config and frame transfer types](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/lib/studio/stream/camera_isolate.dart#L1-L160)
- [Capture loop and latest frame drop pattern](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/lib/studio/stream/camera_isolate.dart#L360-L570)
- [Frame sample send, free, and cleanup](https://github.com/dob-world/livestyler-frame-server/blob/c5f89451a4d1156e06c9d8993b857e729bc967e6/lib/studio/stream/camera_isolate.dart#L570-L780)

Observed behavior:

- Camera open/capture is owned by a separate `CaptureWorker` isolate.
- The code uses a latest-frame-drop pattern, keeping only the newest frame and freeing older frames.
- `_CaptureFrameSample` uses `TransferableTypedData`.
- There is still one Dart heap copy from FFI memory to `Uint8List` before transfer.
- The worker opens and closes the camera on the same thread, which is important for COM/MF lifetime behavior.

Implication:

- A gesture path implemented in Dart should sample only at low frequency and never transfer all frames.
- A more optimal implementation keeps preprocessing and inference in native code, then sends only compact landmarks/events to Dart.
- If Dart-level prototyping is needed, sample 10fps or lower, downscale first, and pass a native sidecar buffer pointer to the worker instead of sending sampled frame bytes through the isolate message.

## Recommended Integration Pattern

```text
MF/DS capture backend
  -> normalized BGRA frame
  -> realtime passthrough stream/video path
  -> gesture sampler
       - target 8-10fps by default
       - allow 15fps only after 30fps video output is verified
       - time gate and worker-idle check
       - latest-only slot, queue size 1
       - discard stale frames
       - 1/4 scale by default
       - 1/2 scale only for fallback/reacquisition
       - crop tracked-hand ROI when available
       - emit landmarks/events, not full frames
```

Rules:

- Do not run gesture inference on the camera callback thread.
- Do not block frame capture while waiting for gesture inference.
- Do not copy every FHD frame into Dart.
- Do not let gesture routing add work to the 30fps output path beyond an atomic/latest-frame handoff or bounded reference-count operation.
- Gate sampling by time and worker availability, not by building a queue of every Nth frame.
- Keep scaling and ROI crop on the sidecar gesture path only; never scale the passthrough output path for gesture needs.
- For FHD input, use 1/4 scale 480x270 as the normal sidecar sample and 1/2 scale 960x540 only when the detector needs more spatial detail.
- Use monotonic timestamps so dynamic gestures can compute velocity and hold duration accurately.
- Preserve the camera stream's original cadence and resolution for video output; only the side path is downscaled.

Flutter isolate implication:

- The current Flutter example correctly moves model inference into a long-lived detector isolate.
- The current Flutter example also uses native-heap sidecar buffers and sends pointer address/length metadata to that detector isolate.
- Camera preview/control through Flutter camera plugins still belongs to the plugin/native texture path and should stay on the root-isolate UI side.
- If camera capture or sample conversion affects UI pacing, the production fix is a native MF/DirectShow or AVFoundation sidecar tap that prepares the downscaled gesture buffer before Dart, not a secondary isolate that tries to own `CameraPreview`.

## Open Questions for Implementation

- Whether the production app is Windows-only or cross-platform affects the first implementation choice.
- If Windows-only, ONNX Runtime DirectML/OpenVINO can become the long-term native path.
- If cross-platform, MediaPipe Tasks or a wrapper around MediaPipe hand landmarker is more portable.
- If the main app already uses D3D textures internally, the best gesture tap may be a GPU texture-to-small-tensor path instead of BGRA CPU readback.
