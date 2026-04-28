//
//  Generated file. Do not edit.
//

// clang-format off

#include "generated_plugin_registrant.h"

#include <camera_windows/camera_windows.h>
#include <hand_detection/hand_detection_plugin.h>
#include <pose_detection/pose_detection_plugin.h>

void RegisterPlugins(flutter::PluginRegistry* registry) {
  CameraWindowsRegisterWithRegistrar(
      registry->GetRegistrarForPlugin("CameraWindows"));
  HandDetectionPluginRegisterWithRegistrar(
      registry->GetRegistrarForPlugin("HandDetectionPlugin"));
  PoseDetectionPluginRegisterWithRegistrar(
      registry->GetRegistrarForPlugin("PoseDetectionPlugin"));
}
