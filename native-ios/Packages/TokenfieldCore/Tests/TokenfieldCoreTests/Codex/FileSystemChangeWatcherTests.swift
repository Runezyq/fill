import Foundation
import XCTest
@testable import TokenfieldCore

final class FileSystemChangeWatcherTests: XCTestCase {
    func testFiresDebouncedCallbackOnFileWrite() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fs-watcher-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("live.jsonl")
        try Data("line1\n".utf8).write(to: file)

        let expectation = expectation(description: "Watcher notifies on append")
        expectation.assertForOverFulfill = false
        let watcher = FileSystemChangeWatcher(debounceInterval: 0.05) {
            expectation.fulfill()
        }
        defer { watcher.stop() }

        watcher.updatePaths([dir, file])

        // Give the watcher queue a brief moment to register descriptors, then append
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) {
            if let handle = try? FileHandle(forWritingTo: file) {
                try? handle.seekToEnd()
                try? handle.write(contentsOf: Data("line2\n".utf8))
                try? handle.close()
            }
        }

        wait(for: [expectation], timeout: 2.0)
    }
}
