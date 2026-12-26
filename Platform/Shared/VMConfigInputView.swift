//
// Copyright © 2020 osy. All rights reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//

import SwiftUI
#if os(macOS)
import AVFoundation
#endif

struct VMConfigInputView: View {
    @Binding var config: UTMQemuConfigurationInput
    let hasUsbSupport: Bool
    var hasGameControllerSupport: Bool = false
    var hasMacCameraSupport: Bool = false
    /// The guest is only offered the built-in iSight (Mac OS X on PowerPC)
    var isISightOnly: Bool = false

    var body: some View {
        VStack {
            Form {
                DetailedSection("USB", description: "If enabled, the default input devices will be emulated on the USB bus.") {
                    VMConfigConstantPicker("USB Support", selection: $config.usbBusSupport)
                        .disabled(!hasUsbSupport)
                }
                
                #if WITH_USB
                if config.usbBusSupport != .disabled {
                    Section(header: Text("USB Sharing")) {
                        if !jb_has_usb_entitlement() {
                            Text("USB sharing not supported in this build of UTM.")
                        }
                        Toggle(isOn: $config.hasUsbSharing) {
                            Text("Share USB devices from host")
                        }
                        NumberStepper("Maximum Shared USB Devices", value: $config.maximumUsbShare, in: UTMQemuConfigurationInput.maximumUsbShareRange, onEditingChanged: validateMaxUsb)
                            #if os(macOS)
                            .padding(.bottom) // the space a section's description leaves
                            #endif
                    }.disabled(!jb_has_usb_entitlement())
                }
                #endif
                
                #if os(macOS)
                if hasGameControllerSupport && config.usbBusSupport != .disabled {
                    DetailedSection("Game Controller", description: "Gives the guest a USB gamepad that Mac OS X recognises without a driver, driven by the game controller connected to this Mac.") {
                        Toggle(isOn: $config.hasGameController) {
                            Text("Use host game controller")
                        }
                    }
                }
                if hasMacCameraSupport && config.usbBusSupport != .disabled {
                    Section(header: Text("Camera")) {
                        if isISightOnly {
                            Toggle(isOn: Binding(get: { config.macCamera != .disabled },
                                                 set: { config.macCamera = $0 ? .isight : .disabled })) {
                                Text("Built-in iSight")
                            }
                        } else {
                            VMConfigConstantPicker("Camera", selection: $config.macCamera)
                        }
                        if config.macCamera != .disabled {
                            HostCameraPicker(selection: $config.hostCamera)
                        }
                    }
                }
                #endif
                
                GestureSettingsSection()
            }
        }
    }
    
    private func validateMaxUsb(editing: Bool) {
        guard !editing else {
            return
        }
        config.clampMaximumUsbShare()
    }
}

#if os(macOS)
/// Chooses which of this Mac's cameras the guest sees.
private struct HostCameraPicker: View {
    @Binding var selection: String?
    @State private var cameras: [[String: String]] = []
    
    var body: some View {
        Picker("Host Camera", selection: $selection) {
            Text("Automatic").tag(String?.none)
            ForEach(cameras, id: \.self) { camera in
                Text(camera["Name"] ?? "").tag(camera["UID"])
            }
            if let selection = selection, !cameras.contains(where: { $0["UID"] == selection }) {
                Text("Not connected").tag(String?.some(selection))
            }
        }
        .onAppear(perform: update)
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in update() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in update() }
    }
    
    private func update() {
        cameras = VIMCameraCapture.hostCameras()
    }
}
#endif

fileprivate enum UsbSupport: Int, Identifiable {
    case off
    case usb2
    case usb3
    
    var id: Int {
        self.rawValue
    }
}

#if os(macOS) || os(visionOS)
struct GestureSettingsSection: View {
    var body: some View {
        EmptyView()
    }
}
#else
struct GestureSettingsSection: View {
    var body: some View {
        Section(header: Text("Additional Settings")) {
            Button(action: {
                UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!, options: [:], completionHandler: nil)
            }, label: {
                Text("Gesture and Cursor Settings")
            })
        }
    }
}
#endif

struct VMConfigInputView_Previews: PreviewProvider {
    @State static private var config = UTMQemuConfigurationInput()
    
    static var previews: some View {
        VMConfigInputView(config: $config, hasUsbSupport: true)
            #if os(macOS)
            .scrollable()
            #endif
    }
}
