# RGB Camera Gesture Detection Research Summary

Last updated: 2026-04-28

이 디렉토리는 RGB 카메라 입력 스트림에서 별도 제스처 처리용 프레임을 샘플링해 사람의 손/팔/발 기반 UI 조작을 구현하기 위한 조사 자료를 모아둔다. 목표는 FHD 화면에서 버튼/오브젝트 선택, 스크롤, 손 제스처 명령을 충분한 정확도로 처리하되, 카메라 영상 스트림과 기존 GPU 이미징/추론 작업을 방해하지 않는 것이다.

## 결론 요약

1. 1차 구현은 **Pose Landmarker Lite로 사람/팔/발을 먼저 잡고, Hand Landmarker를 wrist ROI에 붙이는 staged tracking**을 권장한다.
   - 이유: 손만 찾으면 사람, 팔, 발, 좌우 의미를 안정적으로 잡기 어렵다. pose 33 landmarks로 어깨/팔꿈치/손목/무릎/발목/뒤꿈치/발끝을 먼저 잡아야 한다.
   - 30fps 영상 출력을 보호하기 위해 pose는 기본 8-10fps, FHD 1/4 입력, `num_poses=1`, tracking 재사용으로 제한한다.
   - 15fps 제스처 샘플링은 실제 영상 출력이 안정적으로 30fps를 유지하는 것이 확인된 뒤에만 허용한다.

   현재 Flutter FFI 예제에는 첫 실행 가능한 다중 사람 prototype으로 **MoveNet MultiPose Lightning + flutter_litert**를 추가했고, 비교용으로 **pose_detection 3.0.0 YOLOv8n + BlazePose Lite** 백엔드도 선택 가능하게 넣었다. 또한 **hand_detection 3.0.0**을 `HandNet` 토글로 추가해서 pose가 만든 wrist ROI만 최대 4개까지 224x224 crop으로 손 전용 21 landmark/gesture 모델에 전달한다. MoveNet 추론은 별도 Dart worker isolate 안에서 실행되며, sidecar RGB sample은 native heap에 만들고 worker에는 pointer address/length만 전달한다. `pose_detection`과 `hand_detection` 경로는 패키지 내부의 background isolate/OpenCV Mat 경로를 사용한다. 예제 UI는 전처리, pose 추론, hand 추론, sidecar 전체 시간, p95, duty 지표를 실시간으로 표시한다.

2. **MediaPipe Gesture Recognizer**는 빠른 프로토타입과 정적 손 제스처 분류에는 좋지만, 30fps 출력 제약에서는 상시 실행 모델로 두지 않는다.
   - 기본 제스처: `Closed_Fist`, `Open_Palm`, `Pointing_Up`, `Thumb_Down`, `Thumb_Up`, `Victory`, `ILoveYou`, `None`.
   - 커스텀 `.task` 모델 학습으로 정적 제스처를 추가할 수 있다.
   - 사용한다면 command gesture 확인용으로 3-5fps 또는 hand-stable 상태에서만 실행한다.

3. 장기 Windows 네이티브 통합은 **OpenCV Zoo MediaPipe hand ONNX + ONNX Runtime DirectML/OpenVINO** 경로가 유력하다.
   - 장점: 기존 Windows MF/DirectShow 카메라 플러그인 구조에 붙이기 쉽고, I/O Binding으로 GPU/CPU 복사를 통제할 수 있다.
   - 단점: detection/landmark 후처리, tracking, smoothing, gesture classifier를 직접 구현해야 한다.

4. 전통적 OpenCV만으로 손 제스처 전체를 처리하는 방식은 1차 후보로 낮다.
   - 조명, 피부색, 배경, 소매, 카메라 노이즈에 취약하다.
   - 단, 이미 추적된 손 ROI에서 optical flow, motion energy, wave 감지 보조 기능으로는 유용하다.

## 우선순위

| 우선순위 | 후보 | 용도 | 예상 부하 | 판단 |
| --- | --- | --- | --- | --- |
| P0 | Pose Landmarker Lite + Hand Landmarker ROI + 자체 상태 머신 | 사람/팔/발 anchor, 손 정밀 제스처 | pose 8-10fps, hand ROI 조건부 실행 | 1차 구현 |
| P0 prototype | MoveNet MultiPose Lightning + flutter_litert + wrist ROI refinement | 다중 사람 body pose, 손모양 후보 | 256px/512px sidecar, 단일 pass 최대 6명, `Hand` 모드 ROI 후보 분석 | 예제 구현 완료 |
| P0 comparison | pose_detection YOLOv8n + BlazePose Lite | 33-landmark body pose, 최대 10명 비교 | 256px/512px BGR sidecar, detector+landmarker라 MoveNet보다 무거울 가능성 | 예제 선택 백엔드 구현 |
| P0 hand ROI | hand_detection full + gesture classifier | wrist ROI 21 hand landmark, 손모양 라벨 | ROI 224px, 기본 off, 최대 4 ROI/frame | 예제 토글 구현 |
| P1 | OpenCV Zoo handpose ONNX + ONNX Runtime | Windows 네이티브 최적화, DirectML/OpenVINO | ROI/int8/네이티브 유지 시 낮음, 복사 최적화 가능 | 30fps 보호형 장기 최적화 |
| P1 | Holistic Landmarker | pose + hands 통합 프로토타입 | face landmark 비용이 불필요할 수 있음 | 빠른 검증 |
| P2 | MediaPipe Gesture Recognizer | 기본/커스텀 정적 손 제스처 분류 | 3-5fps 보조 실행 권장, 상시 실행 비권장 | 프로토타입/보조 |
| P2 | HaGRID / dynamic_gestures | 커스텀 제스처 학습/평가 데이터 | 학습/평가 비용 큼, 런타임 모델 별도 | 데이터/검증 |
| P3 | 전통적 OpenCV | 제한된 환경의 보조 감지 | 모델 비용 낮지만 튜닝/오탐 비용 큼 | 보조 기능 |

## 권장 아키텍처

카메라 영상 스트림은 실시간 패스스루 경로로 그대로 출력하고, 제스처 처리는 별도 sidecar 경로에서 선별 샘플링한다. 출력 경로에서는 스케일 변환이나 모델 추론을 하지 않는다.

```text
Camera Capture MF/DS
  -> realtime passthrough output path at 30fps
  -> non-blocking sidecar gesture tap
       -> time gate + worker-idle sampling
       -> latest-only slot, no backlog
       -> 1/4 scale default, 1/2 scale fallback, or tracked-hand ROI
       -> native buffer pointer handoff, no Dart byte transfer
       -> pose landmark inference in worker isolate at 8-10fps default
       -> wrist-driven hand ROI inference only when needed
       -> temporal smoothing and gesture state machine
       -> UI action events
```

핵심 제약:

- 제스처 경로는 카메라 캡처와 영상 출력 경로를 절대 block하지 않는다.
- 30fps 출력 프레임 예산은 33.3ms이므로, 제스처 모델 추론은 이 예산 안에 직접 넣지 않고 별도 worker에서 stale frame을 폐기한다.
- 현재 Flutter 예제는 추론을 worker isolate로 분리하고, sample buffer는 native pointer로 넘긴다. 단, 카메라 플러그인 callback과 preview texture 제어는 여전히 Flutter/plugin 경계에 있다. 카메라 callback 자체가 UI에 영향을 주면 isolate로 `CameraPreview`를 옮기는 것이 아니라 AVFoundation 또는 MF/DirectShow native sidecar tap에서 downscale/copy를 처리해야 한다.
- 큐 길이는 1로 유지하고 오래된 샘플은 폐기한다.
- FHD 기준 sidecar 입력은 1/4 스케일인 480x270을 기본으로 사용한다.
- 1/2 스케일인 960x540은 손이 작거나 tracking confidence가 낮아 재탐색이 필요한 경우의 fallback으로 둔다.
- 제품 기본 상호작용은 한 명을 우선 선택하되, 화면에 여러 사람이 들어오는 환경 검증을 위해 예제 prototype은 MoveNet MultiPose를 사용한다. 현재 예제는 단일 MoveNet pass 최대 6명으로 제한하고, 추가 예산은 여러 명 확대보다 손 ROI 정밀화에 사용한다.
- 손은 pose의 wrist/elbow/shoulder anchor가 안정적인 경우에만 ROI로 추론한다. 두 손은 UI 요구가 명확할 때만 켠다.
- 발/다리는 pose의 ankle/heel/foot-index landmarks로 먼저 처리하고, 별도 foot 모델은 보류한다.
- 프레임은 전체 FHD가 아니라 1/4, 1/2 fallback, 또는 손 ROI만 제스처 모델에 넣는다.
- Gesture Recognizer나 커스텀 분류기는 매 샘플마다 실행하지 말고, Hand Landmarker 결과가 안정적일 때 command confirmation 용도로 제한한다.

## 문서 목록

- [camera-stream-reference.md](camera-stream-reference.md): `dob-world/livestyler-frame-server` `feature/webrtc-like` 브랜치의 Windows MF/DirectShow 카메라 캡처 구조 분석.
- [gesture-technology-candidates.md](gesture-technology-candidates.md): MediaPipe, OpenCV/ONNX, HaGRID, 전통적 OpenCV 후보 비교와 부하/정확도/리스크.
- [open-source-resources.md](open-source-resources.md): 공개 저장소, 데이터셋, 공식 문서, 참고 URL 목록.
- [implementation-plan.md](implementation-plan.md): 단계별 구현 계획, 런타임 구조, 제스처 상태 머신, 계측 지표.
- [system-load-and-accuracy-notes.md](system-load-and-accuracy-notes.md): 후보별 부하 예측, 프레임 복사량, 정확도 리스크, 측정 기준.
- [body-part-tracking-plan.md](body-part-tracking-plan.md): 손/팔/발 트래킹을 위한 pose-first staged detector 구성.
- [flutter-ffi-movenet-prototype.md](flutter-ffi-movenet-prototype.md): Flutter FFI 예제에 추가된 MoveNet MultiPose 구현, `pose_detection` 비교 백엔드, `hand_detection` ROI 백엔드 기록.
- [research-artifact-inventory.md](research-artifact-inventory.md): 조사 산출물 위치, 임시 checkout 처리 내역, 재현 명령.

## 빠른 검색 키워드

- `MF/DirectShow`: Windows 카메라 캡처, Media Foundation, DirectShow fallback.
- `latest-frame-drop`: 최신 프레임만 유지하는 비동기 처리 패턴.
- `passthrough`: 30fps 영상 출력 경로를 원본 스트림 그대로 유지하는 구조.
- `1/4 scale`: FHD 기준 480x270, 기본 제스처 샘플 크기.
- `1/2 scale`: FHD 기준 960x540, 손이 작거나 재탐색이 필요할 때 쓰는 fallback.
- `Pose Landmarker`: 사람, 팔, 다리, 발 anchor를 잡는 33개 body landmark 모델.
- `MoveNet MultiPose`: 1-pass 최대 6명, 17개 COCO-style body keypoint를 찾는 현재 Flutter 예제 prototype 모델.
- `pose_detection`: YOLOv8n + BlazePose Lite로 최대 10명, 33개 body landmark를 비교하는 현재 Flutter 예제 선택 백엔드.
- `hand_detection`: wrist ROI에만 적용하는 현재 Flutter 예제 선택형 손 전용 21 landmark/gesture 백엔드.
- `movenet_multipose_lightning_tflite_float16_1`: 현재 asset으로 적용한 최신 공개 TFLite MultiPose Lightning 버전. 2026-04-28 확인 시 version 2는 없음.
- `Hand Landmarker`: wrist ROI 안에서 손 21개 랜드마크 기반 포인팅/클릭/스크롤 처리.
- `Holistic Landmarker`: pose + face + hand 통합 검증용 모델.
- `Gesture Recognizer`: 정적 손 제스처 분류, 커스텀 `.task`.
- `ONNX Runtime`: Windows 네이티브 추론, DirectML/OpenVINO, I/O Binding.
- `HaGRID`: FullHD 정적 손 제스처 데이터셋.
- `dynamic_gestures`: HaGRID 기반 동적 제스처 학습/추론 참고.
- `copy bandwidth`: FHD BGRA와 1/4, 1/2, ROI 샘플의 메모리 대역폭 차이.
- `Perf`: Flutter 예제의 전처리/추론/sidecar total/p95/duty 실시간 부하 지표.
- `artifact inventory`: 임시 조사 산출물이 어디에 반영됐는지 추적하는 목록.
