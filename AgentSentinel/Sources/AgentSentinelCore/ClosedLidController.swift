import Foundation
import Darwin

public enum ClosedLidError: Error { case ownedByAnotherTool, invalidJournal, unexpectedState }

/// All system effects are injected. Production uses fixed pmset arguments; tests never change system settings.
public final class ClosedLidController {
    public private(set) var holding = false
    private let journal: URL
    private let readDisabled: () throws -> Bool
    private let writeDisabled: (Bool) throws -> Void
    public init(journal: URL, readDisabled: @escaping () throws -> Bool, writeDisabled: @escaping (Bool) throws -> Void) {
        self.journal = journal; self.readDisabled = readDisabled; self.writeDisabled = writeDisabled
    }
    public func recover() throws {
        guard FileManager.default.fileExists(atPath: journal.path) else { holding = false; return }
        let attributes = try FileManager.default.attributesOfItem(atPath: journal.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid(),
              (attributes[.size] as? Int ?? .max) < 4096 else { throw ClosedLidError.invalidJournal }
        let data = try Data(contentsOf: journal)
        guard let record = try JSONSerialization.jsonObject(with: data) as? [String:Int], record == ["original":0] else { throw ClosedLidError.invalidJournal }
        try writeDisabled(false)
        guard try !readDisabled() else { throw ClosedLidError.unexpectedState }
        try FileManager.default.removeItem(at: journal)
        holding = false
    }
    public func setEnabled(_ enabled: Bool) throws {
        if !enabled { try recover(); return }
        if holding {
            guard try readDisabled() else { holding = false; throw ClosedLidError.unexpectedState }
            return
        }
        try recover()
        guard try !readDisabled() else { throw ClosedLidError.ownedByAnotherTool }
        let parent = journal.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard parent.standardizedFileURL == parent.resolvingSymlinksInPath().standardizedFileURL else { throw ClosedLidError.invalidJournal }
        let attributes = try FileManager.default.attributesOfItem(atPath: parent.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid() else { throw ClosedLidError.invalidJournal }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        let data = try JSONSerialization.data(withJSONObject: ["original":0])
        try data.write(to: journal, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: journal.path)
        do {
            try writeDisabled(true)
            guard try readDisabled() else { throw ClosedLidError.unexpectedState }
            holding = true
        } catch { try? recover(); throw error }
    }
}
