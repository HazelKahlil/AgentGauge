import Foundation
import XCTest

/// Share immutable executables while keeping each installation path and account directory private to its test.
func cliFixture(_ name: String) throws -> URL {
    try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
}
