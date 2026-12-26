import XCTest
@testable import SwiftTune
@testable import SwiftTuneCore

final class QualityInspectionTests: XCTestCase {
    // Hold metadata responses until the test has exercised the UI. Log real
    // subprocess starts to observe the concurrency limit and single-row retry.
    private struct Stub {
        let root: URL
        var binary: URL { root.appendingPathComponent("yt-dlp") }
        var attempts: [String] {
            let log = (try? String(contentsOf: root.appendingPathComponent("attempts"), encoding: .utf8)) ?? ""
            return log.split(separator: "\n").map(String.init)
        }
        func signal(_ name: String) throws { try Data().write(to: root.appendingPathComponent(name)) }

        init(root: URL, count: Int) throws {
            self.root = root
            let script = #"""
            #!/bin/sh
            set -eu
            cd "$(dirname "$0")"
            case "$*" in
              *--flat-playlist*)
                case "$*" in *--dump-json*) ;; *) exit 10 ;; esac
                n=1
                while [ "$n" -le \#(count) ]; do
                  printf '{"id":"abcdefghij%s","title":"测试歌曲 %s","duration":100}\n' "$n" "$n"
                  n=$((n+1))
                done
                exit 0 ;;
            esac
            for option in --skip-download --simulate "-f bestaudio/best" --print; do
              case " $* " in *" $option "*) ;; *) exit 11 ;; esac
            done
            id=
            for arg in "$@"; do
              case "$arg" in https://www.youtube.com/watch\?v=abcdefghij*) id=$(printf '%s' "$arg" | cut -d= -f2) ;; esac
            done
            test -n "$id"
            touch "active.$$"
            trap 'rm "active.$$"' EXIT
            set -- active.*
            if [ "$#" -gt 3 ]; then touch exceeded; fi
            printf '%s\n' "$id" >> attempts
            n=0
            while [ ! -f release ]; do
              n=$((n+1)); [ "$n" -lt 240 ] || exit 12
              sleep 0.05
            done
            if [ "$id" = abcdefghij2 ] && [ -f fail-once ]; then
              rm fail-once
              echo 'HTTP Error 403' >&2
              exit 1
            fi
            rate=160
            if [ -f distinct-rates ]; then
              case "$id" in
                abcdefghij1) rate=96 ;;
                abcdefghij2) rate=256 ;;
                abcdefghij3) rate=128 ;;
              esac
            fi
            printf '{"acodec":"opus","vcodec":"none","abr":%s,"asr":48000,"duration":100}\n' "$rate"
            """#
            try script.write(to: binary, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        }
    }

    @MainActor private func withController(count: Int, _ body: (QualityUpgradeController, Stub) async throws -> Void) async throws {
        let root = try Fixtures.temp()
        defer { try? FileManager.default.removeItem(at: root) }
        let stub = try Stub(root: root, count: count)
        var settings = AppSettings()
        settings.ytDLPPath = stub.binary.path
        let player = AudioPlayerEngine(audioEnabled: false, mediaCommandsEnabled: false)
        let controller = QualityUpgradeController(original: Fixtures.track("测试歌曲", artist: ""),
            paths: .init(root: root), settings: settings, mainPlayer: player, audioEnabled: false) { _ in
                XCTFail("Inspection must not replace audio")
            }
        controller.enabledSources = [.youtube]
        do { try await body(controller, stub) }
        catch { controller.close(); await controller.cleanupTask?.value; throw error }
        controller.close()
        await controller.cleanupTask?.value
        XCTAssertFalse(player.auditionActive)
    }

    @MainActor private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while !condition() {
            guard ContinuousClock.now < deadline else { throw SwiftTuneError.message("等待音轨探测测试超时") }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    @MainActor func testSearchIsInteractiveWhileBoundedProbesReadMetadataOnly() async throws {
        try await withController(count: 6) { controller, stub in
            controller.search()
            try await waitUntil { controller.candidates.count == 6 && stub.attempts.count >= 3 }
            XCTAssertFalse(controller.isBusy)
            XCTAssertEqual(controller.candidates.filter { $0.inspection == .checking }.count, 3)
            let ids = Set(controller.candidates.map(\.id))
            try stub.signal("release")
            try await waitUntil { controller.candidates.allSatisfy { $0.inspection == .complete } }
            XCTAssertEqual(Set(controller.candidates.map(\.id)), ids)
            XCTAssertEqual(stub.attempts.count, 6)
            XCTAssertFalse(FileManager.default.fileExists(atPath: stub.root.appendingPathComponent("exceeded").path))
            for row in controller.candidates {
                XCTAssertEqual(row.audioCodec.lowercased(), "opus")
                XCTAssertEqual(row.bitrateKbps, 160)
                XCTAssertEqual(row.sampleRateHz, 48000)
                XCTAssertEqual(row.status, .candidate)
                XCTAssertNil(row.downloadedURL)
            }
            XCTAssertNil(controller.selectedID)
            XCTAssertFalse(FileManager.default.fileExists(atPath: controller.workspace.path))
        }
    }

    @MainActor func testVisibleCandidatesSortByInspectedQualityAndKeepSkippedRowsLast() async throws {
        try await withController(count: 3) { controller, stub in
            XCTAssertEqual(controller.sortOrder, .quality)
            try stub.signal("distinct-rates")
            controller.search()
            try await waitUntil { stub.attempts.count == 3 && controller.visibleCandidates.count == 3 }
            let ids = Set(controller.visibleCandidates.map(\.id))
            XCTAssertEqual(Set(controller.visibleCandidates.map(\.relevanceScore)).count, 1)
            try stub.signal("release")
            try await waitUntil { controller.candidates.allSatisfy { $0.inspection == .complete } }
            XCTAssertEqual(controller.visibleCandidates.map(\.bitrateKbps), [256, 128, 96])
            let highest = try XCTUnwrap(controller.visibleCandidates.first)

            controller.sortOrder = .match
            XCTAssertEqual(Set(controller.visibleCandidates.map(\.id)), ids)
            XCTAssertEqual(controller.visibleCandidates.count, 3)
            controller.skip(highest)
            XCTAssertEqual(controller.visibleCandidates.last?.id, highest.id)
            XCTAssertEqual(controller.visibleCandidates.last?.status, .skipped)
            controller.sortOrder = .quality
            XCTAssertEqual(controller.visibleCandidates.map(\.bitrateKbps), [128, 96, 256])
        }
    }

    @MainActor func testFailureCanBeRetriedWithoutReprobingSuccessfulRows() async throws {
        try await withController(count: 2) { controller, stub in
            try stub.signal("fail-once")
            try stub.signal("release")
            controller.search()
            try await waitUntil {
                controller.candidates.contains { $0.inspection == .complete } &&
                controller.candidates.contains { if case .unavailable = $0.inspection { return true }; return false }
            }
            XCTAssertTrue(controller.error.isEmpty)
            let failed = try XCTUnwrap(controller.candidates.first { $0.sourceURL.absoluteString.hasSuffix("abcdefghij2") })
            XCTAssertEqual(failed.status, .candidate)
            controller.retryInspection(failed)
            try await waitUntil { controller.candidates.allSatisfy { $0.inspection == .complete } }
            XCTAssertEqual(stub.attempts.sorted(), ["abcdefghij1", "abcdefghij2", "abcdefghij2"])
            XCTAssertEqual(controller.candidates.first { $0.id == failed.id }?.bitrateKbps, 160)
        }
    }

    @MainActor func testSkipWhileInspectingCannotBeUndoneByLateMetadata() async throws {
        try await withController(count: 2) { controller, stub in
            controller.search()
            try await waitUntil { stub.attempts.count == 2 }
            let skipped = try XCTUnwrap(controller.candidates.first)
            controller.skip(skipped)
            try stub.signal("release")
            try await waitUntil { controller.candidates.contains { $0.id != skipped.id && $0.inspection == .complete } }
            let row = try XCTUnwrap(controller.candidates.first { $0.id == skipped.id })
            XCTAssertEqual(row.status, .skipped)
            XCTAssertTrue(row.audioCodec.isEmpty)
        }
    }

    @MainActor func testClosingDuringInspectionDiscardsLateResults() async throws {
        try await withController(count: 1) { controller, stub in
            controller.search()
            try await waitUntil { !stub.attempts.isEmpty }
            controller.close()
            try stub.signal("release")
            await controller.cleanupTask?.value
            XCTAssertFalse(controller.candidates.contains { $0.inspection == .complete || !$0.audioCodec.isEmpty })
            XCTAssertTrue(controller.error.isEmpty)
        }
    }
}
