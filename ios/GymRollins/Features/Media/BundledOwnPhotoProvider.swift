import Foundation
import GymCore

/// GymRollins' own exercise photos shipped in the app bundle (Resources/OwnPhotos, copied as the `OwnPhotos` folder),
/// named `own-<exerciseId>-<frame>.jpg` with frame 0 = start position, 1 = end position. They replace the
/// free-exercise-db stopgap one exercise at a time: drop the files in, no mapping to edit.
struct BundledOwnPhotoProvider: ExerciseMediaProvider {
    static let prefix = "own-"
    static let folder = "OwnPhotos"

    private let photos: [String: [URL]]

    /// `files`: candidate bundle resources; anything not matching the naming scheme is ignored.
    init(files: [URL]) {
        var frames: [String: [(frame: Int, url: URL)]] = [:]
        for url in files {
            guard let (id, frame) = Self.parse(url.lastPathComponent) else { continue }
            frames[id, default: []].append((frame, url))
        }
        photos = frames.mapValues { $0.sorted { $0.frame < $1.frame }.map(\.url) }
    }

    static func bundled(_ bundle: Bundle = .main) -> BundledOwnPhotoProvider {
        BundledOwnPhotoProvider(files: bundle.urls(forResourcesWithExtension: "jpg", subdirectory: folder) ?? [])
    }

    func media(for exercise: Exercise) -> ExerciseMedia? {
        photos[exercise.id].map { ExerciseMedia(photos: $0, animation: nil, source: .own) }
    }

    /// `own-0453-1.jpg` -> ("0453", 1); a custom exercise's `own-custom-<uuid>-0.jpg` -> ("custom-<uuid>", 0), so
    /// the owner's own exercises (pendulum squat, JM press, …) get photos too.
    static func parse(_ name: String) -> (id: String, frame: Int)? {
        guard name.hasPrefix(prefix), name.hasSuffix(".jpg") else { return nil }
        let stem = name.dropFirst(prefix.count).dropLast(4)
        guard let dash = stem.lastIndex(of: "-") else { return nil }
        let id = String(stem[..<dash])
        guard let frame = Int(stem[stem.index(after: dash)...]), frame >= 0, isExerciseId(id) else { return nil }
        return (id, frame)
    }

    /// A library id ("0453") or a custom exercise's ("custom-" + a lowercase UUID).
    static func isExerciseId(_ id: String) -> Bool {
        if !id.isEmpty, id.allSatisfy(\.isNumber) { return true }
        guard id.hasPrefix("custom-") else { return false }
        let uuid = id.dropFirst("custom-".count)
        return UUID(uuidString: String(uuid)) != nil && uuid == uuid.lowercased()
    }
}
