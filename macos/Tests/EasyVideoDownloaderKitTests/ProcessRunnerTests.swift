import Darwin
import Foundation
import XCTest
@testable import EasyVideoDownloaderKit

final class ProcessRunnerTests: XCTestCase {
    func testLargeConcurrentStdoutAndStderrDoNotDeadlock() async throws {
        let script = "( /usr/bin/yes abcdefgh | head -n 25000 ); ( /usr/bin/yes zzzzzzzz | head -n 25000 ) 1>&2"
        let start = Date()
        let result = try await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script],
            timeout: 15
        )
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertGreaterThanOrEqual(result.stdout.utf8.count, 225_000)
        XCTAssertGreaterThanOrEqual(result.stderr.utf8.count, 225_000)
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }

    func testTimeoutKillsChildAndReturnsPromptly() async throws {
        let start = Date()
        do {
            _ = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["30"],
                timeout: 0.4
            )
            XCTFail("Expected timeout")
        } catch let error as ProcessRunnerError {
            XCTAssertEqual(error, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 3.0)
    }

    func testPreCancelledHandleCancelsOnAttach() async throws {
        let handle = ProcessHandle()
        handle.cancel()
        do {
            _ = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["30"],
                handle: handle
            )
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // Expected.
        }
    }

    func testProcessTreeKillerFindsAndStopsGrandchildren() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 60 & sleep 61 & wait"]
        try process.run()
        let rootPID = process.processIdentifier
        defer { ProcessTreeKiller.terminateTree(rootPID: rootPID, gracePeriod: 0.1) }

        try await Task.sleep(nanoseconds: 400_000_000)
        let table = ProcessTreeKiller.snapshotProcessTable()
        let descendants = ProcessTreeKiller.descendants(of: rootPID, in: table)
        XCTAssertGreaterThanOrEqual(descendants.count, 2)

        let knownTarget = try XCTUnwrap(descendants.first)
        ProcessTreeKiller.terminateTree(rootPID: rootPID, gracePeriod: 0.8)
        let stopDeadline = Date().addingTimeInterval(2)
        while process.isRunning && Date() < stopDeadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }

        let deadline = Date().addingTimeInterval(3)
        while kill(knownTarget, 0) == 0 && Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNotEqual(kill(knownTarget, 0), 0, "Child process should be terminated and reaped")
    }

    func testDescendantsBFSHandlesMultipleLevels() {
        let entries: [(pid: Int32, ppid: Int32)] = [
            (10, 1), (11, 10), (12, 10), (13, 11), (20, 99),
        ]
        let found = Set(ProcessTreeKiller.descendants(of: 10, in: entries))
        XCTAssertEqual(found, Set([11, 12, 13]))
    }
}
