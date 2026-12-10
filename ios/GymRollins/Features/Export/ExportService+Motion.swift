import Foundation
import GymCore
import GymWatchLink

// Settings' "Izvozi gibanje ure": the watch's motion recordings and labels.json in one ZIP, for building the rep
// counter on the owner's own sets.
extension ExportService {
    enum MotionExportError: Error {
        case noRecordings
        case zipFailed
    }

    /// "Fitnese-motion-<time>.zip" holding a folder with every recording (.fnmo) and labels.json.
    func writeMotionExportFile() throws -> URL {
        let files = MotionRecordingStore.files()
        guard !files.isEmpty else { throw MotionExportError.noRecordings }
        let name = "Fitnese-motion-\(Self.fileTimestamp(now()))"
        let zipURL = try Self.freshExportURL(name: name, ext: "zip")
        let folder = Self.exportDirectory.appendingPathComponent(name, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        for file in files {
            try fm.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent))
        }
        let labels = MotionRecordingStore.labels(files: files, workouts: try workouts.recent(limit: 10_000),
                                                 exerciseName: exerciseName, now: now(),
                                                 counts: MotionRecordingStore.counts())
        try labels.jsonData().write(to: folder.appendingPathComponent("labels.json"), options: .atomic)
        try Self.zip(folder, to: zipURL)
        return zipURL
    }

    /// Zips a folder with the system's own archiver (a coordinated read "for uploading" hands over a ZIP of it).
    private static func zip(_ folder: URL, to destination: URL) throws {
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading,
                                       error: &coordinatorError) { zipped in
            do { try FileManager.default.copyItem(at: zipped, to: destination) } catch { copyError = error }
        }
        if let error = coordinatorError ?? copyError { throw error }
        guard FileManager.default.fileExists(atPath: destination.path) else { throw MotionExportError.zipFailed }
    }
}
