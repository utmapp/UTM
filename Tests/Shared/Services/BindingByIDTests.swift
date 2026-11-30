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

/// `byID` bindings find their element by id, so they keep working after other elements are
/// removed and do not trap once their own element is gone.
final class BindingByIDTests: XCTestCase {
    private struct Item: Identifiable {
        let id = UUID()
        var text: String
    }

    private final class Model {
        var items: [Item]

        init(_ texts: [String]) {
            items = texts.map { Item(text: $0) }
        }
    }

    func testReadsTheElementByIdAfterOthersAreRemoved() {
        let model = Model(["a", "b", "c"])
        let items = Binding { model.items } set: { model.items = $0 }
        let last = items.byID[2]
        model.items.remove(at: 0)
        XCTAssertEqual(last.wrappedValue.text, "c")
        last.wrappedValue.text = "C"
        XCTAssertEqual(model.items.map(\.text), ["b", "C"])
    }

    func testReadsTheLastValueAndDropsWritesOnceTheElementIsRemoved() {
        let model = Model(["a", "b"])
        let items = Binding { model.items } set: { model.items = $0 }
        let last = items.byID[1]
        model.items.removeAll()
        XCTAssertEqual(last.wrappedValue.text, "b")
        last.wrappedValue.text = "x"
        XCTAssertTrue(model.items.isEmpty)
    }
}
