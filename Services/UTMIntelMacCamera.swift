//
// Copyright © 2026 Turing Software, LLC. All rights reserved.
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

import AVFoundation

/// Gives an Intel Mac OS X guest the host's cameras through QEMU's `usb-camera`, as
/// VirtualIntelMac's Autosense mode does: a host camera runs only while the guest uses it.
///
/// Without the user's permission the guest still has the camera, with a black picture.
@MainActor
final class UTMIntelMacCamera {
    private let capture = VIMCameraCapture()
    private let socketPath: String
    private let functions: Int
    private let hostCamera: String?
    private var notificationObservers: [NSObjectProtocol] = []

    /// - Parameters:
    ///   - socketPath: Socket of the camera's chardev. QEMU creates it.
    ///   - functions: Number of cameras the guest's device has
    ///   - frameRate: Frame rate the guest's device has
    ///   - hostCamera: Unique ID of the host camera to use, nil to choose automatically
    init(socketPath: String, functions: Int, frameRate: Int, hostCamera: String?) {
        self.socketPath = socketPath
        self.functions = functions
        self.hostCamera = hostCamera
        capture.frameRate = UInt32(frameRate)
    }

    func start() {
        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            notificationObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.update() }
            })
        }
        capture.driverChanged = { isLoaded in
            logger.info("Intel Mac camera: the guest driver \(isLoaded ? "took" : "released") the camera")
        }
        update()
        capture.start(withSocketPath: socketPath, functions: UInt(functions), guestOpened: nil) { message in
            logger.info("Intel Mac camera: \(message)")
        }
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                Task { @MainActor in self?.update() }
            }
        }
    }

    func stop() {
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        notificationObservers = []
        capture.stop()
    }

    private func update() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .denied || status == .restricted {
            logger.warning("Intel Mac camera: no permission to use the camera")
        }
        let cameras = VIMCameraCapture.hostCameras(forUID: hostCamera)
        capture.update(withCameras: cameras, mode: "autosense",
                       preferredUID: cameras.first?["UID"] ?? "",
                       enabled: status == .authorized)
    }
}
