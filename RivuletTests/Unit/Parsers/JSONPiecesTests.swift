// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class JSONPiecesTests: XCTestCase {
    private func names(_ json: String, perPiece: Int = 2) -> [String]? {
        JSONPieces.map(Data(json.utf8), perPiece: perPiece) { $0["name"] as? String }
    }

    func test_aListReadInPiecesIsWhole() {
        let tricky = #" [{"name":"a, [b] \"c\" \\","ids":[1,2]}, {"name":"é"},{"name":"3","in":{"x":[{}]}} ,{"name":"4"},{"name":"5"}]"#
        for size in 1...6 {
            XCTAssertEqual(names(tricky, perPiece: size), [#"a, [b] "c" \"#, "é", "3", "4", "5"], "\(size) per piece")
        }
        XCTAssertEqual(names("\u{FEFF}[]"), [])
    }

    func test_whatIsNotAListIsLeftToTheCaller() {
        for json in ["", "false", #"{"name":"a"}"#, #"{"list":[{"name":"a"}]}"#, #"[{"name":"a"},{"name":"#, "<html>[1]</html>", "[{,}]"] {
            XCTAssertNil(names(json), json)
        }
    }
}
