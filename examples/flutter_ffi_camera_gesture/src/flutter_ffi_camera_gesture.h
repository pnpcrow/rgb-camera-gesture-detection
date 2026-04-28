#ifndef FLUTTER_FFI_CAMERA_GESTURE_H_
#define FLUTTER_FFI_CAMERA_GESTURE_H_

#include <stdint.h>

#if _WIN32
#define FFI_PLUGIN_EXPORT __declspec(dllexport)
#else
#define FFI_PLUGIN_EXPORT
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct GestureDetector GestureDetector;

typedef struct GestureFrameResult {
  int32_t frame_index;
  int32_t frame_width;
  int32_t frame_height;
  int32_t scale_divisor;
  int32_t active;
  int32_t gesture;
  float confidence;
  float center_x;
  float center_y;
  float box_left;
  float box_top;
  float box_right;
  float box_bottom;
  float motion_x;
  float motion_y;
  float motion_score;
  float mean_luma;
} GestureFrameResult;

FFI_PLUGIN_EXPORT const char* gesture_detector_version(void);

FFI_PLUGIN_EXPORT GestureDetector* gesture_detector_create(void);

FFI_PLUGIN_EXPORT void gesture_detector_destroy(GestureDetector* detector);

FFI_PLUGIN_EXPORT void gesture_detector_reset(GestureDetector* detector);

FFI_PLUGIN_EXPORT int32_t gesture_detector_process_luma(
    GestureDetector* detector,
    const uint8_t* luma,
    int32_t width,
    int32_t height,
    int32_t row_stride,
    int32_t scale_divisor,
    int64_t timestamp_us,
    GestureFrameResult* out_result);

#ifdef __cplusplus
}
#endif

#endif  // FLUTTER_FFI_CAMERA_GESTURE_H_
