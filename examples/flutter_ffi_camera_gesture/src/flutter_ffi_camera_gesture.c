#include "flutter_ffi_camera_gesture.h"

#include <stdlib.h>
#include <string.h>

#define GESTURE_IDLE 0
#define GESTURE_PRESENT 1
#define GESTURE_MOVE_LEFT 2
#define GESTURE_MOVE_RIGHT 3
#define GESTURE_MOVE_UP 4
#define GESTURE_MOVE_DOWN 5
#define GESTURE_WAVE 6
#define GESTURE_HOLD 7

struct GestureDetector {
  uint8_t* previous_luma;
  int32_t previous_width;
  int32_t previous_height;
  int32_t capacity;
  int32_t has_previous;
  int32_t frame_index;
  int32_t last_direction;
  int32_t direction_changes;
  int64_t last_direction_us;
  int64_t last_wave_us;
  float last_center_x;
  float last_center_y;
  int32_t has_last_center;
};

static int32_t ensure_capacity(GestureDetector* detector, int32_t pixels) {
  if (detector->capacity >= pixels) {
    return 1;
  }

  uint8_t* resized = (uint8_t*)realloc(detector->previous_luma, pixels);
  if (resized == NULL) {
    return 0;
  }

  detector->previous_luma = resized;
  detector->capacity = pixels;
  detector->has_previous = 0;
  detector->has_last_center = 0;
  return 1;
}

static float clamp01(float value) {
  if (value < 0.0f) {
    return 0.0f;
  }
  if (value > 1.0f) {
    return 1.0f;
  }
  return value;
}

static int32_t abs_i32(int32_t value) { return value < 0 ? -value : value; }

static void fill_empty_result(GestureDetector* detector,
                              int32_t width,
                              int32_t height,
                              int32_t scale_divisor,
                              float mean_luma,
                              GestureFrameResult* out_result) {
  memset(out_result, 0, sizeof(GestureFrameResult));
  out_result->frame_index = detector->frame_index;
  out_result->frame_width = width;
  out_result->frame_height = height;
  out_result->scale_divisor = scale_divisor;
  out_result->gesture = GESTURE_IDLE;
  out_result->mean_luma = mean_luma;
}

static int32_t direction_from_motion(float motion_x, float motion_y) {
  const float abs_x = motion_x < 0.0f ? -motion_x : motion_x;
  const float abs_y = motion_y < 0.0f ? -motion_y : motion_y;
  if (abs_x < 0.08f && abs_y < 0.08f) {
    return GESTURE_PRESENT;
  }
  if (abs_x >= abs_y) {
    return motion_x < 0.0f ? GESTURE_MOVE_LEFT : GESTURE_MOVE_RIGHT;
  }
  return motion_y < 0.0f ? GESTURE_MOVE_UP : GESTURE_MOVE_DOWN;
}

FFI_PLUGIN_EXPORT const char* gesture_detector_version(void) {
  return "ffi-luma-motion-demo/0.1.0";
}

FFI_PLUGIN_EXPORT GestureDetector* gesture_detector_create(void) {
  GestureDetector* detector = (GestureDetector*)calloc(1, sizeof(GestureDetector));
  return detector;
}

FFI_PLUGIN_EXPORT void gesture_detector_destroy(GestureDetector* detector) {
  if (detector == NULL) {
    return;
  }
  free(detector->previous_luma);
  free(detector);
}

FFI_PLUGIN_EXPORT void gesture_detector_reset(GestureDetector* detector) {
  if (detector == NULL) {
    return;
  }
  detector->previous_width = 0;
  detector->previous_height = 0;
  detector->has_previous = 0;
  detector->frame_index = 0;
  detector->last_direction = GESTURE_IDLE;
  detector->direction_changes = 0;
  detector->last_direction_us = 0;
  detector->last_wave_us = 0;
  detector->last_center_x = 0.0f;
  detector->last_center_y = 0.0f;
  detector->has_last_center = 0;
}

FFI_PLUGIN_EXPORT int32_t gesture_detector_process_luma(
    GestureDetector* detector,
    const uint8_t* luma,
    int32_t width,
    int32_t height,
    int32_t row_stride,
    int32_t scale_divisor,
    int64_t timestamp_us,
    GestureFrameResult* out_result) {
  if (detector == NULL || luma == NULL || out_result == NULL || width <= 0 ||
      height <= 0 || row_stride < width || scale_divisor <= 0) {
    return -1;
  }

  const int32_t pixels = width * height;
  if (!ensure_capacity(detector, pixels)) {
    return -2;
  }

  detector->frame_index += 1;

  uint64_t sum = 0;
  for (int32_t y = 0; y < height; ++y) {
    const uint8_t* row = luma + (y * row_stride);
    for (int32_t x = 0; x < width; ++x) {
      sum += row[x];
    }
  }

  const float mean = (float)sum / (float)pixels;
  const int32_t can_compare_previous =
      detector->has_previous && detector->previous_width == width &&
      detector->previous_height == height;

  int32_t min_x = width;
  int32_t min_y = height;
  int32_t max_x = -1;
  int32_t max_y = -1;
  int32_t active_count = 0;
  int32_t motion_count = 0;
  double weighted_x = 0.0;
  double weighted_y = 0.0;
  double weight_sum = 0.0;

  for (int32_t y = 0; y < height; ++y) {
    const uint8_t* row = luma + (y * row_stride);
    for (int32_t x = 0; x < width; ++x) {
      const int32_t index = y * width + x;
      const int32_t value = row[x];
      const int32_t previous =
          can_compare_previous ? detector->previous_luma[index] : value;
      const int32_t diff = abs_i32(value - previous);
      const int32_t contrast = abs_i32(value - (int32_t)mean);
      int32_t strength = 0;

      if (diff > 18) {
        strength += diff;
        motion_count += 1;
      }
      if (contrast > 45) {
        strength += contrast / 2;
      }

      if (strength >= 28) {
        active_count += 1;
        if (x < min_x) min_x = x;
        if (y < min_y) min_y = y;
        if (x > max_x) max_x = x;
        if (y > max_y) max_y = y;
        weighted_x += (double)x * (double)strength;
        weighted_y += (double)y * (double)strength;
        weight_sum += (double)strength;
      }

      detector->previous_luma[index] = (uint8_t)value;
    }
  }

  detector->previous_width = width;
  detector->previous_height = height;
  detector->has_previous = 1;

  if (active_count == 0 || weight_sum <= 0.0) {
    detector->has_last_center = 0;
    fill_empty_result(detector, width, height, scale_divisor, mean, out_result);
    return 0;
  }

  const float denom_x = width > 1 ? (float)(width - 1) : 1.0f;
  const float denom_y = height > 1 ? (float)(height - 1) : 1.0f;
  const float center_x = clamp01((float)(weighted_x / weight_sum) / denom_x);
  const float center_y = clamp01((float)(weighted_y / weight_sum) / denom_y);
  const float confidence =
      clamp01((float)active_count / ((float)pixels * 0.08f));
  const float motion_score =
      clamp01((float)motion_count / ((float)pixels * 0.04f));

  float motion_x = 0.0f;
  float motion_y = 0.0f;
  if (detector->has_last_center) {
    motion_x = center_x - detector->last_center_x;
    motion_y = center_y - detector->last_center_y;
  }

  int32_t gesture = direction_from_motion(motion_x, motion_y);
  if (confidence > 0.18f && motion_score < 0.04f) {
    gesture = GESTURE_HOLD;
  }

  if (gesture == GESTURE_MOVE_LEFT || gesture == GESTURE_MOVE_RIGHT) {
    if (detector->last_direction != GESTURE_IDLE &&
        detector->last_direction != gesture &&
        timestamp_us - detector->last_direction_us < 1200000) {
      detector->direction_changes += 1;
    } else if (timestamp_us - detector->last_direction_us >= 1200000) {
      detector->direction_changes = 0;
    }
    detector->last_direction = gesture;
    detector->last_direction_us = timestamp_us;
    if (detector->direction_changes >= 2 &&
        timestamp_us - detector->last_wave_us > 800000) {
      gesture = GESTURE_WAVE;
      detector->last_wave_us = timestamp_us;
      detector->direction_changes = 0;
    }
  }

  detector->last_center_x = center_x;
  detector->last_center_y = center_y;
  detector->has_last_center = 1;

  memset(out_result, 0, sizeof(GestureFrameResult));
  out_result->frame_index = detector->frame_index;
  out_result->frame_width = width;
  out_result->frame_height = height;
  out_result->scale_divisor = scale_divisor;
  out_result->active = 1;
  out_result->gesture = gesture;
  out_result->confidence = confidence;
  out_result->center_x = center_x;
  out_result->center_y = center_y;
  out_result->box_left = clamp01((float)min_x / denom_x);
  out_result->box_top = clamp01((float)min_y / denom_y);
  out_result->box_right = clamp01((float)max_x / denom_x);
  out_result->box_bottom = clamp01((float)max_y / denom_y);
  out_result->motion_x = motion_x;
  out_result->motion_y = motion_y;
  out_result->motion_score = motion_score;
  out_result->mean_luma = mean;

  return 0;
}
