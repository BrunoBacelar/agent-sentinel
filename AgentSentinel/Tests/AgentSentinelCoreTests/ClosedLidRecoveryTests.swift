import Foundation
import Testing
@testable import AgentSentinelCore

struct ClosedLidRecoveryTests {
    func fixture(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try body(root.appendingPathComponent("owner.json"))
    }
    @Test func acquireWritesJournalBeforeSystemChangeAndReleases() throws {
        try fixture { journal in
            var disabled = false
            let controller = ClosedLidController(journal: journal, readDisabled: { disabled }, writeDisabled: { value in
                #expect(FileManager.default.fileExists(atPath: journal.path))
                disabled = value
            })
            try controller.setEnabled(true)
            #expect(disabled && controller.holding)
            try controller.setEnabled(false)
            #expect(!disabled && !controller.holding)
            #expect(!FileManager.default.fileExists(atPath: journal.path))
        }
    }
    @Test func restartedHelperRecoversPersistedChange() throws {
        try fixture { journal in
            var disabled = false
            let first = ClosedLidController(journal: journal, readDisabled: { disabled }, writeDisabled: { disabled = $0 })
            try first.setEnabled(true)
            let restarted = ClosedLidController(journal: journal, readDisabled: { disabled }, writeDisabled: { disabled = $0 })
            try restarted.recover()
            #expect(!disabled)
            #expect(!FileManager.default.fileExists(atPath: journal.path))
        }
    }
    @Test func preExistingExternalBlockIsNotClaimedOrCleared() throws {
        try fixture { journal in
            var writes = 0
            let controller = ClosedLidController(journal: journal, readDisabled: { true }, writeDisabled: { _ in writes += 1 })
            #expect(throws: ClosedLidError.self) { try controller.setEnabled(true) }
            #expect(writes == 0)
            try controller.setEnabled(false)
            #expect(writes == 0)
        }
    }
    @Test func failedRestoreRetainsJournalForNextRecovery() throws {
        try fixture { journal in
            var disabled = false, failRestore = false
            let controller = ClosedLidController(journal: journal, readDisabled: { disabled }, writeDisabled: { value in
                if !value && failRestore { throw CocoaError(.fileWriteNoPermission) }
                disabled = value
            })
            try controller.setEnabled(true)
            failRestore = true
            #expect(throws: (any Error).self) { try controller.setEnabled(false) }
            #expect(FileManager.default.fileExists(atPath: journal.path))
            failRestore = false
            try controller.recover()
            #expect(!disabled)
        }
    }
    @Test func invalidJournalNeverChangesGlobalState() throws {
        try fixture { journal in
            try Data(#"{"original":1}"#.utf8).write(to: journal)
            var writes = 0
            let controller = ClosedLidController(journal: journal, readDisabled: { false }, writeDisabled: { _ in writes += 1 })
            #expect(throws: ClosedLidError.self) { try controller.recover() }
            #expect(writes == 0)
        }
    }
}
