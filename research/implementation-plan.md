# Implementation Plan

This plan assumes the camera input stream is the source of truth and gesture recognition is a non-blocking side path.

## Phase 0: Measurement Baseline

Goal: establish camera pipeline timing before adding gesture inference.

Tasks:

- Measure camera capture FPS, frame interval jitter, and dropped frames.
- Measure existing CPU/GPU usage with representative imaging and inference workload enabled.
- Identify where frames are normalized to BGRA or GPU textures.
- Confirm whether gesture processing can run in native code before Dart/Flutter frame copying.

Output:

- Baseline metrics file for target hardware.
- Decision on first prototype location: Dart-level sample path or native gesture worker.

Recommended metrics:

- Camera capture FPS.
- Capture-to-preview latency.
- CPU process usage.
- GPU 3D/compute/video usage.
- Per-frame copy time.
- FHD BGRA copy bandwidth.

## Phase 1: Low-Risk Prototype

Goal: validate interaction design quickly with person-aware body tracking.

Implementation:

- Use MediaPipe Pose Landmarker Lite as the first-stage person/body tracker.
- Use MediaPipe Hand Landmarker only on wrist-driven hand ROIs.
- Sample frames at 8fps initially, then test 10fps.
- Treat 15fps as a maximum only if 30fps output remains stable under full workload.
- Keep the main camera output as realtime passthrough at the original resolution/cadence.
- Downscale only the sidecar gesture sample.
- Use FHD 1/4 scale, 480x270, as the default sidecar sample.
- Use FHD 1/2 scale, 960x540, only when hand size is too small, confidence is low, or reacquisition fails at 1/4.
- Track one person only initially.
- Track one dominant hand only initially; enable second hand only when a gesture requires it.
- Use pose ankle/heel/foot-index landmarks for foot/leg gestures before adding any specialized foot model.
- Run detection/tracking off the camera thread.
- Emit landmarks and confidence to a small gesture state machine.

Gesture events to implement first:

- `person_present`
- `hand_present`
- `body_anchor_lost`
- `pointer_move`
- `hover_start`
- `hover_end`
- `click_confirmed`
- `scroll_start`
- `scroll_delta`
- `scroll_end`
- `open_palm`
- `closed_fist`
- `wave`
- `foot_raise`

Success criteria:

- Camera/video path shows no visible stutter.
- Pointer movement feels stable at FHD.
- Click/select false positives are rare enough for interactive testing.
- Average gesture processing stays under the provisional budget.

Frame routing policy for 30fps output:

- Do not route every camera frame into the gesture worker.
- Use a time gate: at most one gesture sample every 100-125ms for 8-10fps.
- If the gesture worker is still busy, skip the new sample.
- Do not keep a backlog.
- Prefer passing a native frame reference or already-downscaled 1/4 sample instead of copying FHD BGRA.
- If 1/2 fallback is needed, use it temporarily and return to 1/4 or ROI after tracking stabilizes.
- Emit only compact landmarks/events back to the UI path.
- Run pointer smoothing at UI/display cadence using the latest accepted landmarks; model inference itself does not need display cadence.
- Current Flutter prototype status: the MoveNet LiteRT interpreter is owned by a Dart worker isolate, and sampled RGB buffers are native heap allocations passed by pointer address/length. The UI isolate no longer waits synchronously for the model pass after a sample is submitted, and it no longer sends frame bytes through the isolate message.
- Remaining prototype bottleneck: camera plugin callback handling and RGB downscale still occur after the frame reaches Dart. If this affects UI pacing, move the sidecar sample creation into the native camera backend rather than moving `CameraPreview` to another Flutter isolate.

Provisional budget:

- Video output: maintain 30fps, with no visible stutter.
- Inference: 8-10fps default.
- Inference upper bound: 15fps only after measurement.
- Gesture path queue: length 1.
- End-to-end gesture event latency: below 120ms target, below 180ms acceptable.
- Average CPU: target under 5% additional process CPU on target hardware.
- Average GPU: target under 2-4ms per sampled frame if GPU inference is used.
- Output frame pacing: p95 frame interval should stay near 33.3ms and should not exceed about 36.7ms under normal load.
- Hard failure: sustained output below 30fps.

## Phase 2: UI Interaction State Machine

Goal: convert raw landmarks into reliable UI actions.

Recommended state machine:

```text
Idle
  -> CandidateHand
  -> Hover
  -> Armed
  -> Activated
  -> Cooldown
```

State behavior:

- `Idle`: no reliable hand.
- `CandidateHand`: hand detected but confidence or stability is not yet enough.
- `Hover`: pointer is stable over a target or scrollable area.
- `Armed`: confirmation gesture is active, such as pinch, fist, or dwell hold.
- `Activated`: click/scroll/command event emitted.
- `Cooldown`: suppress repeated activation for a short duration.

Temporal filters:

- Require 3-5 sampled frames or 150-300ms stability before activation.
- Use 300-700ms cooldown after click or command gestures.
- Use hysteresis for gesture enter/exit thresholds.
- Smooth pointer coordinates with exponential smoothing or One Euro Filter.

## Gesture Mapping

### Person, Limb, and Hand Landmarks

Pose landmarks:

- Use shoulders, elbows, and wrists for arm tracking and pointing intent.
- Use hips, knees, ankles, heels, and foot index landmarks for foot/leg commands.
- Use pose visibility/confidence to gate all hand and foot gestures.

Hand landmarks:

- Run hand inference only after wrist ROI is stable.
- Use hand landmarks for pinch, fist, open palm, finger direction, and final click confirmation.

Reject rules:

- Reject hand gestures if wrist/elbow/shoulder confidence is low.
- Reject foot gestures if ankle/heel/foot-index confidence is low.
- Reject action if pose anchor is lost, even if a hand-like blob is visible.

### Pointer and Selection

Inputs:

- Shoulder, elbow, and wrist landmarks from pose.
- Wrist landmark.
- Index fingertip.
- Index MCP/PIP joints.
- Palm center estimate from wrist/index MCP/pinky MCP.

Mapping:

- Use index fingertip for fine pointer mode when the hand is pointing.
- Use shoulder-elbow-wrist vector for coarse arm movement.
- Use palm center or wrist-to-index vector for fine hand movement.
- Map normalized camera coordinates to screen coordinates using calibration.

Recommended calibration:

- Start with simple normalized viewport mapping.
- Add user calibration points if UI precision is not sufficient.
- Consider affine or homography mapping if the camera is not centered.

Activation options:

- Dwell: pointer holds on target for 250-450ms.
- Pinch: thumb tip and index tip distance below threshold for 80-150ms.
- Grab: open palm to closed fist while target is locked.

Avoiding accidental clicks:

- Do not click immediately on hover.
- Require target lock before pinch/fist activation.
- Ignore activation if pointer velocity is above threshold.
- Use cooldown after activation.

### Scrolling

Option A: Grab-scroll

- Enter scroll mode when closed fist or pinch is detected over a scrollable region.
- Vertical hand movement maps to scroll delta.
- Release fist/pinch to stop.

Option B: Open-palm velocity scroll

- Open palm over scrollable region arms scroll mode.
- Vertical palm velocity maps to scroll delta.
- Deadzone suppresses small jitter.

Recommendation:

- Implement grab-scroll first. It gives a clearer start/end signal and reduces accidental scrolling.

### Static Command Gestures

Open palm:

- Use for attention, stop, or neutral select mode.

Closed fist:

- Use for grab, hold, or click confirmation.

Pointing:

- Use for pointer mode or directional command.

Thumb gestures:

- Use only for explicit command UX if needed.

Implementation:

- For first version, infer these from landmarks by geometry.
- If geometry rules become brittle, add MediaPipe Gesture Recognizer or a custom classifier.

### Wave

Detection:

- Track wrist or palm center horizontal velocity over 0.6-1.2s.
- Require at least two direction changes with sufficient amplitude.
- Require hand presence confidence during the full window.

Cost:

- Very low if hand landmarks already exist.
- No additional model needed.

## Phase 3: Runtime Optimization

Goal: reduce copies and isolate gesture workload.

Optimization checklist:

- Keep gesture queue latest-only.
- Drop stale frames before preprocessing.
- Run detector only when tracking is lost.
- Use 1/4 scale as the normal global detector input.
- Escalate to 1/2 scale only for small hands, low confidence, or reacquisition.
- Crop ROI around the previous hand bounding box.
- Use 224px or 256px ROI for landmark inference when possible.
- Keep only landmarks and events crossing the native/Dart boundary.
- Avoid FHD BGRA transfer for gesture-only processing.
- Use lower worker priority if supported.
- For Flutter prototype work, keep one long-lived detector isolate and one in-flight request. Do not spawn an isolate per frame.
- Keep pointer ownership explicit: the UI side owns the native sidecar buffer and frees it only after worker inference and optional ROI refinement finish.

CPU/GPU decision:

- Start with CPU inference if GPU is already heavily used.
- Compare CPU vs GPU on target hardware with the full app workload active.
- Use GPU only if total frame pacing improves.
- If using ONNX Runtime GPU execution providers, evaluate I/O Binding to avoid implicit copies.
- If GPU inference causes render/composite frame time spikes, keep gesture inference on CPU or move to a lower-rate native ROI path.

## Phase 4: Native Windows Path

Goal: production-grade Windows integration.

Candidate stack:

- Existing MF/DirectShow capture structure from `livestyler-frame-server`.
- OpenCV/libyuv for color conversion and downscale.
- OpenCV Zoo MediaPipe hand ONNX models.
- ONNX Runtime CPU, DirectML, or OpenVINO Execution Provider.
- Native gesture worker emitting compact events.

Work items:

- Port or implement palm detection preprocessing/postprocessing.
- Implement hand ROI tracker.
- Implement hand landmark preprocessing/postprocessing.
- Implement landmark smoothing.
- Implement state machine and event output.
- Add telemetry around every stage.

When to choose this:

- The prototype proves the interaction model.
- MediaPipe Tasks integration is too heavy or hard to package.
- Windows-only performance and copy control are more important than cross-platform reuse.

## Phase 5: Custom Gesture Training

Goal: improve gestures that are hard to express with simple geometry.

Inputs:

- Real camera samples from target environment.
- HaGRID static images for baseline evaluation.
- Dynamic gesture references from `dynamic_gestures`.

Process:

- Log anonymized landmarks, gesture state, and user correction labels.
- Build a small classifier on normalized landmarks and temporal windows.
- Validate against real target UI scenarios.
- Keep classifier output as a signal into the same state machine, not as direct UI activation.

Why not first:

- Training does not solve pointer mapping, smoothing, confirmation, or scroll UX.
- The state machine is still needed to prevent accidental activation.

## Telemetry and Acceptance Criteria

Telemetry:

- Gesture sample FPS.
- Frame age at inference start.
- Preprocess time.
- Inference time.
- Postprocess time.
- UI event latency.
- Dropped gesture samples.
- Hand presence confidence.
- Action confidence.
- CPU usage.
- GPU usage.
- Camera FPS and frame jitter.

Acceptance criteria:

- No measurable degradation to camera/video stream under normal use.
- 30fps video output is maintained while gesture sampling is enabled.
- Gesture event latency usually below 120ms.
- False click rate low enough for repeated UI operation.
- Scroll starts and stops intentionally.
- User can select FHD UI targets sized around 60-96px or larger.
- CPU/GPU overhead remains within the budget on target hardware.

## Immediate Next Step

The Flutter FFI example now has a single-pass MoveNet MultiPose prototype for up to 6 people, body skeleton overlay, wrist ROI markers, and a lightweight `Hand` mode that emits palm/fist/pointing candidates from ROI image features. The immediate next implementation step is to replace that candidate stage with a hand landmark model on those wrist ROIs, classify open palm/fist/pinch/pointing from 21 hand landmarks, and keep that hand model gated by pose confidence and worker-idle sampling.
