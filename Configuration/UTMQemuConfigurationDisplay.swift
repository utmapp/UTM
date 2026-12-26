//
// Copyright © 2022 osy. All rights reserved.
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

import Foundation

/// Settings for a single display.
struct UTMQemuConfigurationDisplay: Codable, Identifiable {
    /// Hardware card to emulate.
    var hardware: any QEMUDisplayDevice = QEMUDisplayDevice_x86_64.virtio_vga
    
    /// Only used for VGA devices.
    var vgaRamMib: Int?
    
    /// If true, attempt to use SPICE guest agent to change the display resolution automatically.
    var isDynamicResolution: Bool = true
    
    /// Filter to use when upscaling.
    ///
    /// Nearest neighbour is only a good fit for low-resolution guests, where it keeps the image
    /// sharp instead of washing it out (#3371); the wizard selects it for those. For a modern
    /// guest the upscale is rarely an integer ratio, so nearest duplicates source pixels
    /// unevenly and looks blocky rather than sharp.
    var upscalingFilter: QEMUScaler = .linear
    
    /// Filter to use when downscaling.
    var downscalingFilter: QEMUScaler = .linear
    
    /// If true, use the true (retina) resolution of the display. Otherwise, use the percieved resolution.
    var isNativeResolution: Bool = false
    
    /// If true, the VMware SVGA II device forwards the guest's OpenGL calls to the host
    /// (PassthroughOpenGL, for Mac OS X Intel guests with the VMsvga2 drivers).
    var isPassthroughOpenGL: Bool = false
    
    let id = UUID()
    
    enum CodingKeys: String, CodingKey {
        case hardware = "Hardware"
        case vgaRamMib = "VgaRamMib"
        case isDynamicResolution = "DynamicResolution"
        case upscalingFilter = "UpscalingFilter"
        case downscalingFilter = "DownscalingFilter"
        case isNativeResolution = "NativeResolution"
        case isPassthroughOpenGL = "PassthroughOpenGL"
    }
    
    init() {
    }
    
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        hardware = try values.decode(AnyQEMUConstant.self, forKey: .hardware)
        vgaRamMib = try values.decodeIfPresent(Int.self, forKey: .vgaRamMib)
        isDynamicResolution = try values.decode(Bool.self, forKey: .isDynamicResolution)
        upscalingFilter = try values.decode(QEMUScaler.self, forKey: .upscalingFilter)
        downscalingFilter = try values.decode(QEMUScaler.self, forKey: .downscalingFilter)
        isNativeResolution = try values.decode(Bool.self, forKey: .isNativeResolution)
        isPassthroughOpenGL = try values.decodeIfPresent(Bool.self, forKey: .isPassthroughOpenGL) ?? false
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hardware.asAnyQEMUConstant(), forKey: .hardware)
        try container.encodeIfPresent(vgaRamMib, forKey: .vgaRamMib)
        try container.encode(isDynamicResolution, forKey: .isDynamicResolution)
        try container.encode(upscalingFilter, forKey: .upscalingFilter)
        try container.encode(downscalingFilter, forKey: .downscalingFilter)
        try container.encode(isNativeResolution, forKey: .isNativeResolution)
        if isPassthroughOpenGL {
            try container.encode(isPassthroughOpenGL, forKey: .isPassthroughOpenGL)
        }
    }
}

// MARK: - Default construction

extension UTMQemuConfigurationDisplay {
    init?(forArchitecture architecture: QEMUArchitecture, target: any QEMUTarget) {
        self.init()
        let rawTarget = target.rawValue
        if !architecture.hasAgentSupport || rawTarget.hasPrefix("pc") || rawTarget == "isapc" {
            isDynamicResolution = false
        }
        if rawTarget.hasPrefix("pc") {
            hardware = QEMUDisplayDevice_i386.cirrus_vga
        } else if rawTarget.hasPrefix("q35") {
            hardware = QEMUDisplayDevice_x86_64.virtio_vga
        } else if rawTarget == "isapc" {
            hardware = QEMUDisplayDevice_x86_64.isa_vga
        } else if rawTarget.hasPrefix("virt-") || rawTarget == "virt" {
            hardware = QEMUDisplayDevice_aarch64.virtio_ramfb
        } else if architecture == .m68k && rawTarget == QEMUTarget_m68k.q800.rawValue {
            hardware = QEMUDisplayDevice_m68k.nubus_macfb
        } else if architecture == .ppc64 && rawTarget == QEMUTarget_ppc64.mac99.rawValue {
            // a Power Mac G5 runs Mac OS X 10.3 to 10.5, which have ATI's driver
            hardware = QEMUDisplayDevice_ppc64.ati_radeon_9700
        } else {
            let cards = architecture.displayDeviceType.allRawValues
            if cards.contains("VGA") {
                hardware = AnyQEMUConstant(rawValue: "VGA")!
            } else if let first = cards.first {
                hardware = AnyQEMUConstant(rawValue: first)!
            } else {
                return nil
            }
        }
    }
}

// MARK: - Conversion of old config format

extension UTMQemuConfigurationDisplay {
    init?(migrating oldConfig: UTMLegacyQemuConfiguration) {
        self.init()
        guard !oldConfig.displayConsoleOnly else {
            return nil
        }
        if let hardwareStr = oldConfig.displayCard {
            hardware = AnyQEMUConstant(rawValue: hardwareStr)!
        }
        isDynamicResolution = oldConfig.displayFitScreen
        isNativeResolution = oldConfig.displayRetina
        if let upscaler = convertScaler(from: oldConfig.displayUpscaler) {
            upscalingFilter = upscaler
        }
        if let downscaler = convertScaler(from: oldConfig.displayDownscaler) {
            downscalingFilter = downscaler
        }
    }
    
    private func convertScaler(from str: String?) -> QEMUScaler? {
        if str == "linear" {
            return .linear
        } else if str == "nearest" {
            return .nearest
        } else {
            return nil
        }
    }
}

// MARK: - Editing rules

extension UTMQemuConfigurationDisplay {
    /// The card renders with the host GPU when it is a GL variant.
    var isGLSupported: Bool {
        hardware.rawValue.contains("-gl-") || hardware.rawValue.hasSuffix("-gl")
    }
    
    /// VGA-compatible cards take a video memory size.
    var hasVgaRamSetting: Bool {
        hardware.rawValue.contains("-vga") || hardware.rawValue == "VGA" || hardware.rawValue == "vmware-svga" ||
            hardware.rawValue.hasPrefix("ati-radeon")
    }
}
