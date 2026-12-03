import Foundation
import ImageIO

struct PetEntry {
    let id: String
    let displayName: String
    let spritesheetPath: String
    let version: Int
    let rows: Int
}

enum PetCatalog {
    private static let petsDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/pets")

    static func scan() -> [PetEntry] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(atPath: petsDir.path)) ?? []
        let custom: [PetEntry] = dirs.sorted().compactMap { dir in
            let petDir = petsDir.appendingPathComponent(dir)
            guard let data = fm.contents(atPath: petDir.appendingPathComponent("pet.json").path),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            let path = petDir.appendingPathComponent(json["spritesheetPath"] as? String ?? "spritesheet.webp").path
            guard let version = detectVersion(path: path) else { return nil }
            return PetEntry(id: json["id"] as? String ?? dir,
                            displayName: json["displayName"] as? String ?? dir,
                            spritesheetPath: path, version: version, rows: version == 2 ? 11 : 9)
        }
        // The application bundle stores the same original asset as swift run's resource bundle.
        let bundled = Bundle.main.url(forResource: "codex", withExtension: "webp")
            ?? Bundle.module.url(forResource: "codex", withExtension: "webp")
        guard let bundled else { return custom }
        return [PetEntry(id: "builtin:codex", displayName: "Codex", spritesheetPath: bundled.path, version: 2, rows: 11)] + custom
    }

    static func detectVersion(path: String) -> Int? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width == 1536 else { return nil }
        return height == 2288 ? 2 : height == 1872 ? 1 : nil
    }
}
