//
// Copyright © 2021 osy. All rights reserved.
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

struct VMQEMUSettingsView: View {
    @ObservedObject var config: UTMQemuConfiguration
    @EnvironmentObject private var data: UTMData

    @State private var infoActive: Bool = true
    @State private var isResetConfig: Bool = false
    @State private var isNewDriveShown: Bool = false
    @State private var isCustomArgumentsEnabled: Bool
    
    init(config: UTMQemuConfiguration) {
        self.config = config
        self._isCustomArgumentsEnabled = State(initialValue: !config.qemu.additionalArguments.isEmpty)
    }
    
    var body: some View {
        NavigationLink(destination: VMConfigInfoView(config: $config.information).scrollable().settingsToolbar(), isActive: $infoActive) {
            Label("Information", systemImage: "info.circle")
        }
        .accessibilityIdentifier(UTMAccessibilityID.Settings.information)
        NavigationLink {
            VMConfigSystemView(config: $config.system, isResetConfig: $isResetConfig)
                .scrollable()
                .settingsToolbar()
        } label: {
            Label("System", systemImage: "cpu")
        }
        .accessibilityIdentifier(UTMAccessibilityID.Settings.system)
        .onChange(of: isResetConfig) { newValue in
            if newValue {
                config.reset(forArchitecture: config.system.architecture, target: config.system.target)
                isResetConfig = false
                isCustomArgumentsEnabled = false
            }
        }
        NavigationLink {
            VMConfigQEMUView(config: config, isCustomArgumentsEnabled: $isCustomArgumentsEnabled)
                .scrollable()
                .settingsToolbar()
        } label: {
            Label("QEMU", systemImage: "shippingbox")
        }
        .accessibilityIdentifier(UTMAccessibilityID.Settings.qemu)
        if isCustomArgumentsEnabled {
            NavigationLink {
                VMConfigQEMUArgumentsView(config: config)
                    .settingsToolbar()
            } label: {
                Label("Arguments", systemImage: "character.textbox")
                    .padding(.leading)
            }
        }
        NavigationLink {
            VMConfigInputView(config: $config.input, hasUsbSupport: config.system.architecture.hasUsbSupport,
                              hasGameControllerSupport: [.ppc, .ppc64].contains(config.system.architecture) && config.system.target.rawValue == QEMUTarget_ppc.mac99.rawValue,
                              hasMacCameraSupport: config.isIntelMacGuest || config.isMacOSXPPCGuest,
                              isISightOnly: config.isMacOSXPPCGuest)
                .scrollable()
                .settingsToolbar()
        } label: {
            Label("Input", systemImage: "keyboard")
        }
        .accessibilityIdentifier(UTMAccessibilityID.Settings.input)
        NavigationLink {
            VMConfigSharingView(config: $config.sharing)
                .scrollable()
                .settingsToolbar()
        } label: {
            Label("Sharing", systemImage: "person.crop.circle")
        }
        .accessibilityIdentifier(UTMAccessibilityID.Settings.sharing)
        Section(header: Text("Devices")) {
            ForEach($config.displays) { $display in
                NavigationLink {
                    VMConfigDisplayView(config: $display, system: $config.system)
                        .scrollable()
                        .settingsToolbar {
                            ToolbarItem(placement: .destructiveAction) {
                                Button("Remove") {
                                    config.displays.removeAll(where: { $0.id == display.id })
                                    refresh()
                                }
                            }
                        }
                } label: {
                    Label("Display", systemImage: "rectangle.on.rectangle")
                }.contextMenu {
                    DestructiveButton("Remove") {
                        config.displays.removeAll(where: { $0.id == display.id })
                        refresh()
                    }
                }
            }
            ForEach($config.serials) { $serial in
                NavigationLink {
                    VMConfigSerialView(config: $serial, system: $config.system)
                        .scrollable()
                        .settingsToolbar {
                            ToolbarItem(placement: .destructiveAction) {
                                Button("Remove") {
                                    config.serials.removeAll(where: { $0.id == serial.id })
                                    refresh()
                                }
                            }
                        }
                } label: {
                    Label("Serial", systemImage: "rectangle.connected.to.line.below")
                }.contextMenu {
                    DestructiveButton("Remove") {
                        config.serials.removeAll(where: { $0.id == serial.id })
                        refresh()
                    }
                }
            }
            ForEach($config.networks) { $network in
                NavigationLink {
                    VMConfigNetworkView(config: $network, system: $config.system)
                        .scrollable()
                        .settingsToolbar {
                            ToolbarItem(placement: .destructiveAction) {
                                Button("Remove") {
                                    config.networks.removeAll(where: { $0.id == network.id })
                                    refresh()
                                }
                            }
                        }
                } label: {
                    Label("Network", systemImage: "network")
                }.contextMenu {
                    DestructiveButton("Remove") {
                        config.networks.removeAll(where: { $0.id == network.id })
                        refresh()
                    }
                }
                if network.mode == .emulated {
                    NavigationLink {
                        VMConfigNetworkPortForwardView(config: $network)
                            .settingsToolbar()
                    } label: {
                        Label("Port Forward", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                            .padding(.leading)
                    }
                }
            }
            ForEach($config.sound) { $sound in
                NavigationLink {
                    VMConfigSoundView(config: $sound, system: $config.system)
                        .scrollable()
                        .settingsToolbar {
                            ToolbarItem(placement: .destructiveAction) {
                                Button("Remove") {
                                    config.sound.removeAll(where: { $0.id == sound.id })
                                    refresh()
                                }
                            }
                        }
                } label: {
                    Label("Sound", systemImage: "speaker.wave.2")
                }.contextMenu {
                    DestructiveButton("Remove") {
                        config.sound.removeAll(where: { $0.id == sound.id })
                        refresh()
                    }
                }
            }
            VMSettingsAddDeviceMenuView(config: config)
        }
        Section(header: Text("Drives")) {
            VMDrivesSettingsView(drives: $config.drives, template: UTMQemuConfigurationDrive(forArchitecture: config.system.architecture, target: config.system.target))
        }
    }

    private func refresh() {
        // SwiftUI bug: if a TextField is focused while a device is removed, the app will crash
        infoActive = true
    }
}

struct VMQEMUSettingsView_Previews: PreviewProvider {
    @State static private var config = UTMQemuConfiguration()
    
    static var previews: some View {
        List {
            VMQEMUSettingsView(config: config)
        }
        .frame(maxWidth: 400)
    }
}
