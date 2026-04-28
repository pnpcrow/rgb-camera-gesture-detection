# Body Part Tracking Plan

Last updated: 2026-04-28

This document updates the gesture architecture after testing the lightweight FFI luminance/motion demo detector. The demo detector proves sidecar routing and overlay plumbing, but it is not a person or limb detector. Accurate interaction should track body pose first, then refine hands and gesture-specific regions.

## Updated Conclusion

The production detector should use a staged landmark pipeline:

```text
30fps camera passthrough
  -> sidecar sampler, 8-10fps, latest-only
       -> global body pose detector at 1/4 scale
            -> person anchor
            -> shoulders, elbows, wrists
            -> hips, knees, ankles, heels, foot index
       -> hand ROI crops from wrist/index pose priors
            -> hand landmark detector only where needed
       -> optional foot/leg gesture rules from pose landmarks
       -> gesture state machine
       -> overlay skeleton + hand/foot action markers
```

This replaces the earlier "hand-only first" plan. Hand-only detection is still useful, but it should run after the body pose model has identified the person and wrist regions.

## Why Body Pose First

The current demo detector uses luminance contrast and motion, so it cannot reliably separate a person from background, lighting changes, moving objects, or camera auto-exposure. A person-aware model is required.

MediaPipe Pose Landmarker is a better first-stage detector because it outputs body landmarks for the whole person, including:

- shoulders
- elbows
- wrists
- hips
- knees
- ankles
- heels
- foot index points

Those landmarks give stable anchors for:

- hand ROI selection
- arm direction
- foot/leg movement
- whole-body presence
- left/right semantic consistency

Source: [MediaPipe Pose Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/pose_landmarker)

## Recommended Runtime Pipeline

### Stage 1: Pose Anchor

Model:

- MediaPipe Pose Landmarker Lite first.
- Alternative: MoveNet Lightning for body-only tracking.

Input:

- FHD 1/4 sidecar frame, roughly 480x270.
- Internally model input is small; MediaPipe Pose model bundle uses 224x224 pose detector and 256x256 pose landmarker inputs.
- Use 1/2 fallback only when the person is small or pose confidence drops.

Output used:

- `left_shoulder`, `right_shoulder`
- `left_elbow`, `right_elbow`
- `left_wrist`, `right_wrist`
- `left_hip`, `right_hip`
- `left_knee`, `right_knee`
- `left_ankle`, `right_ankle`
- `left_heel`, `right_heel`
- `left_foot_index`, `right_foot_index`

Settings:

- `running_mode`: `VIDEO` or `LIVE_STREAM`
- `num_poses`: `1` initially
- `min_pose_detection_confidence`: 0.5-0.7
- `min_pose_presence_confidence`: 0.5-0.7
- `min_tracking_confidence`: 0.5-0.7
- `output_segmentation_masks`: `false`

### Stage 2: Hand Refinement

Model:

- MediaPipe Hand Landmarker or equivalent ONNX hand landmark model.

Input:

- Crop from wrist/hand ROI, not full frame.
- Use wrist, elbow, and hand-index/thumb pose landmarks to estimate crop center and orientation.
- Crop from 1/2 sidecar or native original frame if hand articulation is too poor at 1/4.

Output used:

- palm center
- index fingertip
- thumb tip
- pinch distance
- open palm/fist geometry
- wrist-to-index direction

Run policy:

- Do not run hand model until pose anchor is stable.
- Run for the dominant interaction hand first.
- Run second hand only if a gesture requires two hands.
- Skip hand inference when the wrist confidence is low or hand is outside the interaction region.

### Stage 3: Foot/Leg Rules

Foot gestures do not need a separate hand-like model at first. Pose landmarks are enough for:

- foot raise
- left/right step
- toe/foot direction approximation
- stance width
- leg crossing
- kick-like motion

Use:

- ankle, heel, foot index
- knee and hip for leg vector
- temporal velocity and hold duration

Avoid:

- pixel-level foot segmentation unless pose landmarks are unstable.

## Candidate Priority Update

| Priority | Candidate | Role | Reason |
| --- | --- | --- | --- |
| P0 | Pose Landmarker Lite + Hand Landmarker ROI | Person, arms, feet, precise hand gestures | Best balance for accurate UI gestures without full-frame hand search |
| P1 | Custom ONNX body pose + hand landmark pipeline | Windows native production path | Best long-term memory/copy control |
| P1 | Holistic Landmarker | Fast prototype of body + hands | Useful, but face landmarks are extra cost if face is not needed |
| P2 | MoveNet Lightning + Hand Landmarker | Body-only anchor with low latency | Good if MediaPipe Pose packaging is difficult |
| P3 | Luminance/motion FFI detector | Routing demo only | Not robust enough for real person tracking |

## Holistic Landmarker Option

MediaPipe Holistic Landmarker combines pose, face, and hand landmarkers and outputs 543 landmarks: 33 pose, 468 face, and 21 landmarks per hand. It is useful for validating a full-body landmark UI quickly.

It should not be the default production choice if face landmarks are unnecessary, because face processing adds work that does not help the requested hand/arm/foot gestures.

Source: [MediaPipe Holistic Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/holistic_landmarker)

## Scale Policy

Global pose:

- Default: 1/4 scale.
- Fallback: 1/2 scale for small/distant person or low confidence.
- Pose model should be cheap enough at 8-10fps because its model input is small.

Hand ROI:

- Use wrist-driven crop.
- Prefer 256x256 ROI.
- If 1/4 global pose is stable but hand articulation is poor, crop hand from 1/2 or original sidecar data.

Feet:

- Use pose output directly.
- Do not run a separate foot model until specific foot gestures fail with pose landmarks alone.

## Gesture Mapping With Body Parts

Pointer/select:

- Use shoulder-elbow-wrist vector for coarse pointing.
- Use hand landmarks for fingertip/pinch confirmation.

Scroll:

- Use wrist vertical velocity while hand state is grab/pinch/open palm.
- Use elbow and shoulder to reject accidental body motion.

Wave:

- Use wrist lateral oscillation relative to shoulder.
- Confirm with hand visibility and low torso movement.

Foot command:

- Use ankle/foot-index displacement relative to hip.
- Require a hold or repeated motion window to avoid accidental activation.

Safety filters:

- A gesture should be valid only when the body anchor is stable.
- Reject hand gestures when wrist and elbow confidence are low.
- Reject foot gestures when ankle/foot-index confidence is low.
- Use left/right body semantics from pose to avoid hand swaps.

## Example Implementation Status

The Flutter FFI example now has a first real person/posture tracker:

- MoveNet MultiPose Lightning through `flutter_litert`.
- Up to 6 people per sampled frame from one model pass.
- 17 body keypoints per person.
- Skeleton overlay.
- Wrist-driven hand ROI boxes.
- `Hand` mode that runs lightweight palm/fist/pointing candidate analysis inside wrist ROIs.
- MoveNet inference in a dedicated worker isolate.
- Native-heap RGB sample buffers passed to the worker by pointer address/length, avoiding isolate byte transfer.

The example remains useful for verifying:

- camera selection
- preview passthrough
- sidecar sampling
- pointer-based sample handoff
- 1/4, 1/2, and Hand mode switches
- LiteRT Flutter call path
- overlay rendering

The original C FFI luminance/motion detector remains in the plugin package as a minimal native FFI reference, but the app no longer depends on it for person tracking.

Current limitation: MoveNet MultiPose does not produce 21 hand landmarks, palm orientation, pinch distance, heels, or foot-index landmarks. The current `Hand` mode is only an ROI image-feature candidate stage, not final hand-shape recognition. The next production replacement should extend the detector output from body pose + wrist ROI to body pose + hand landmark arrays:

```c
typedef struct BodyLandmark {
  float x;
  float y;
  float z;
  float confidence;
} BodyLandmark;

typedef struct BodyTrackingResult {
  int32_t pose_count;
  BodyLandmark pose[33];
  int32_t left_hand_count;
  BodyLandmark left_hand[21];
  int32_t right_hand_count;
  BodyLandmark right_hand[21];
} BodyTrackingResult;
```

The overlay should then draw:

- pose skeleton
- hand skeleton
- wrist/ankle confidence
- action-specific markers

See [flutter-ffi-movenet-prototype.md](flutter-ffi-movenet-prototype.md) for implementation details.

## References

- [MediaPipe Pose Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/pose_landmarker)
- [MediaPipe Hand Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/hand_landmarker)
- [MediaPipe Holistic Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/holistic_landmarker)
- [MediaPipe Holistic legacy pipeline notes](https://github.com/google-ai-edge/mediapipe/blob/master/docs/solutions/holistic.md)
- [MoveNet TensorFlow Hub tutorial](https://www.tensorflow.org/hub/tutorials/movenet)
- [MoveNet MultiPose model card](https://storage.googleapis.com/movenet/MoveNet.MultiPose%20Model%20Card.pdf)
