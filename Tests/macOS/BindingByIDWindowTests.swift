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

import XCTest
import SwiftUI
@testable import UTM

/// The settings panes of a VM's devices are bound to elements of the configuration's arrays.
/// With `ForEach($array)`, those bindings hold a position, and a focused text field that commits
/// its value as its device is removed reads past the end of the array and traps the app.
@MainActor
final class BindingByIDWindowTests: XCTestCase {
    private struct Item: Identifiable {
        let id = UUID()
        var text: String
    }

    private final class Model: ObservableObject {
        @Published var items: [Item]
        @Published var selection: UUID?
        @Published var infoActive = true

        init(_ texts: [String]) {
            items = texts.map { Item(text: $0) }
        }
    }

    /// Like a VM's settings: a sidebar with a link per element and a detail pane with a text
    /// field bound through the element. The pane outlives the element's row in the sidebar.
    private struct SettingsView: View {
        @ObservedObject var model: Model

        var body: some View {
            NavigationView {
                List {
                    NavigationLink(destination: Text("Information"), isActive: $model.infoActive) {
                        Text("Information")
                    }
                    ForEach($model.items.byID) { $item in
                        NavigationLink(destination: Form { TextField("Text", text: $item.text) }, tag: item.id, selection: $model.selection) {
                            Text("Item")
                        }
                    }
                }.listStyle(.sidebar)
                Text("")
            }.frame(width: 700, height: 400)
        }
    }

    /// The text field of an element's pane is focused and edited, then the element is removed
    /// and another pane is selected, so SwiftUI commits the field's text through the element's
    /// binding in the next layout.
    func testRemovingTheElementOfAFocusedTextFieldDoesNotTrap() throws {
        let model = Model(["first", "second"])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: SettingsView(model: model))
        window.makeKeyAndOrderFront(nil)
        model.selection = model.items[1].id
        XCTAssertTrue(waitUntil(window) { self.field(in: window, showing: "second") != nil }, "the pane of the element did not open")
        let textField = try XCTUnwrap(field(in: window, showing: "second"))
        XCTAssertTrue(window.makeFirstResponder(textField), "the text field did not take focus")
        let editor = try XCTUnwrap(textField.currentEditor() as? NSTextView, "the text field has no field editor")
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        editor.insertText("!", replacementRange: editor.selectedRange())
        XCTAssertTrue(waitUntil(window) { model.items[1].text == "second!" }, "the edit did not reach the element")
        model.items.removeLast()
        model.infoActive = true
        XCTAssertTrue(waitUntil(window) { self.field(in: window, showing: "second!") == nil }, "the pane of the removed element stayed open")
        XCTAssertEqual(model.items.map(\.text), ["first"])
    }

    /// Runs the main run loop and lays out the window until `condition` holds or 10 seconds pass.
    private func waitUntil(_ window: NSWindow, _ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 10)
        repeat {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            if condition() {
                return true
            }
        } while Date() < deadline
        return false
    }

    private func field(in window: NSWindow, showing text: String) -> NSTextField? {
        textFields(in: window.contentView!).first(where: { $0.stringValue == text })
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        let fields = view.subviews.flatMap { textFields(in: $0) }
        if let field = view as? NSTextField, field.isEditable {
            return [field] + fields
        }
        return fields
    }
}
