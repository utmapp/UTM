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

struct VMContextMenuModifier: ViewModifier {
    @ObservedObject var vm: VMData
    @EnvironmentObject private var data: UTMData
    @State private var showSharePopup = false
    @State private var confirmAction: ConfirmAction?
    @State private var shareItem: VMShareItemModifier.ShareItem?
    #if !os(macOS)
    @Environment(\.editMode) private var editMode
    #endif
    
    func body(content: Content) -> some View {
        bodyFull(content: content)
    }
    
    /// A VM whose details have a Snapshots tab is run without saving changes from there.
    private static func hasSnapshotsTab(_ vm: any UTMVirtualMachine) -> Bool {
        #if WITH_REMOTE
        return false
        #else
        return UTMSnapshotService.isSupported(for: vm)
        #endif
    }
    
    /// Runs an action that shows a VM's settings, after leaving the list's edit mode.
    ///
    /// The settings sheet belongs to the VM's details, which a compact split view does not show
    /// in edit mode. Leaving edit mode clears the list's selection, so the action, which selects
    /// the VM, runs after that.
    private func endingListEditing(_ action: @escaping @MainActor () -> Void) {
        #if !os(macOS)
        if let editMode = editMode, editMode.wrappedValue.isEditing {
            editMode.wrappedValue = .inactive
            Task { @MainActor in
                action()
            }
            return
        }
        #endif
        action()
    }

    /// Full context menu
    /// - Parameter content: Content
    /// - Returns: View
    @ViewBuilder func bodyFull(content: Content) -> some View {
        content.contextMenu {
            #if os(macOS)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([vm.pathUrl])
            } label: {
                Label("Show in Finder", systemImage: "folder")
            }.help("Reveal where the VM is stored.")
            Divider()
            #endif
            #if !WITH_REMOTE // FIXME: implement remote feature
            Button {
                data.close(vm: vm) // close window
                endingListEditing {
                    data.edit(vm: vm)
                }
            } label: {
                Label("Edit", systemImage: "slider.horizontal.3")
            }.disabled(vm.hasSuspendState || !vm.isModifyAllowed)
            .help("Modify settings for this VM.")
            #endif
            if vm.hasSuspendState || !vm.isStopped {
                Button {
                    confirmAction = .confirmStopVM(vm: vm)
                } label: {
                    Label("Stop", systemImage: "stop")
                }.help("Stop the running VM.")
            } else if !vm.isModifyAllowed { // paused
                Button {
                    data.run(vm: vm)
                } label: {
                    Label("Resume", systemImage: "playpause")
                }.help("Resume running VM.")
            } else {
                Divider()
                
                Button {
                    data.run(vm: vm)
                } label: {
                    Label("Run", systemImage: "play")
                }.help("Run the VM in the foreground.")
                
                #if os(macOS) && arch(arm64)
                if #available(macOS 13, *), let appleConfig = vm.config as? UTMAppleConfiguration, appleConfig.system.boot.operatingSystem == .macOS {
                    Button {
                        data.run(vm: vm, options: .bootRecovery)
                    } label: {
                        Label("Run Recovery", systemImage: "lifepreserver.fill")
                    }.help("Boot into recovery mode.")
                }
                #endif
                
                if let wrapped = vm.wrapped, type(of: wrapped).capabilities.supportsDisposibleMode, !Self.hasSnapshotsTab(wrapped) {
                    Button {
                        data.run(vm: vm, options: .bootDisposibleMode)
                    } label: {
                        Label("Run without saving changes", systemImage: "memories")
                    }.help("Run the VM in the foreground, without saving data changes to disk.")
                }
                
                #if os(iOS) || os(visionOS)
                if let qemuConfig = vm.config as? UTMQemuConfiguration {
                    Button {
                        NotificationCenter.default.post(name: NSNotification.InstallGuestTools, object: vm.wrapped!)
                    } label: {
                        Label("Install Windows Guest Tools…", systemImage: "wrench.and.screwdriver")
                    }.help("Download and mount the guest tools for Windows.")
                }
                #endif
                
                Divider()
            }
            #if !WITH_REMOTE // FIXME: implement remote feature
            Button {
                shareItem = .utmCopy(vm)
                showSharePopup.toggle()
            } label: {
                Label("Share…", systemImage: "square.and.arrow.up")
            }.help("Share a copy of this VM and all its data.")
            #if os(macOS)
            if !vm.isShortcut {
                Button {
                    confirmAction = .confirmMoveVM(vm: vm)
                } label: {
                    Label("Move…", systemImage: "arrow.down.doc")
                }.disabled(!vm.isModifyAllowed)
                .help("Move this VM from internal storage to elsewhere.")
            }
            #endif
            Button {
                confirmAction = .confirmCloneVM(vm: vm)
            } label: {
                Label("Clone…", systemImage: "doc.on.doc")
            }.help("Duplicate this VM along with all its data.")
            Button {
                endingListEditing {
                    data.busyWorkAsync {
                        try await data.template(vm: vm)
                    }
                }
            } label: {
                Label("New from template…", systemImage: "doc.on.clipboard")
            }.help("Create a new VM with the same configuration as this one but without any data.")
            Divider()
            if vm.isShortcut {
                DestructiveButton {
                    confirmAction = .confirmDeleteVM(vm: vm)
                } label: {
                    Label("Remove", systemImage: "trash")
                }.disabled(!vm.isModifyAllowed)
                .help("Delete this shortcut. The underlying data will not be deleted.")
            } else {
                DestructiveButton {
                    confirmAction = .confirmDeleteVM(vm: vm)
                } label: {
                    Label("Delete", systemImage: "trash")
                }.disabled(!vm.isModifyAllowed)
                .help("Delete this VM and all its data.")
            }
            #endif
        }
        .modifier(VMShareItemModifier(isPresented: $showSharePopup, shareItem: shareItem))
        .modifier(VMConfirmActionModifier(confirmAction: $confirmAction) { action in
            if case .confirmMoveVM(let vm) = action {
                shareItem = .utmMove(vm)
                showSharePopup.toggle()
            }
        })
    }
}
