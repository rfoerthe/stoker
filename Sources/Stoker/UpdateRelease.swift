import Foundation

struct UpdateVersion: Comparable {
    private let core: [Int]
    private let suffix: [String]
    var isBeta: Bool { !suffix.isEmpty }

    init?(_ version: String) {
        let pattern = #"^[0-9]+(?:\.[0-9]+){0,2}(?:-[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*)?(?:\+[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*)?\z"#
        guard version.utf8.count <= 100, version.range(of: pattern, options: .regularExpression) != nil else { return nil }
        let parts = version.prefix { $0 != "+" }.split(separator: "-", maxSplits: 1)
        let fields = parts[0].split(separator: ".")
        let numbers = fields.compactMap { Int($0) }
        guard fields.count == numbers.count else { return nil }
        core = numbers + Array(repeating: 0, count: 3 - numbers.count)
        suffix = parts.count == 2 ? parts[1].split(separator: ".").map(String.init) : []
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.core != rhs.core { return lhs.core.lexicographicallyPrecedes(rhs.core) }
        if lhs.isBeta != rhs.isBeta { return lhs.isBeta }
        for (a, b) in zip(lhs.suffix, rhs.suffix) where a != b {
            let numeric = a.allSatisfy(\.isNumber)
            if numeric != b.allSatisfy(\.isNumber) { return numeric }
            if numeric && a.count != b.count { return a.count < b.count }
            return a < b
        }
        return lhs.suffix.count < rhs.suffix.count
    }
}

struct UpdateRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadUrl: String
        let size: Int
    }

    let tagName: String
    let draft: Bool
    let prerelease: Bool
    let body: String?
    let assets: [Asset]

    var name: String { tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName }
    var image: String { "Stoker-\(name).dmg" }
    var page: String { "https://github.com/rfoerthe/stoker/releases/tag/\(tagName)" }

    func asset(_ filename: String, limit: Int) -> Asset? {
        let expected = "https://github.com/rfoerthe/stoker/releases/download/\(tagName)/\(filename)"
        return assets.first { $0.name == filename && $0.browserDownloadUrl == expected && (1...limit).contains($0.size) }
    }

    static func decode(_ data: Data) throws -> [Self] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([Self].self, from: data)
    }
}

struct UpdateOffer {
    let release: UpdateRelease
    let beta: Bool
    let notes: String
    let image: UpdateRelease.Asset
    let checksum: UpdateRelease.Asset

    static func latest(in releases: [UpdateRelease], current: String, betas: Bool) -> Self? {
        guard let installed = UpdateVersion(current) else { return nil }
        let newer = releases.compactMap { release -> (UpdateRelease, UpdateVersion)? in
            guard !release.draft, let version = UpdateVersion(release.name), version > installed,
                  betas || !(version.isBeta || release.prerelease) else { return nil }
            return (release, version)
        }.sorted { $0.1 > $1.1 }

        for (release, version) in newer {
            guard let image = release.asset(release.image, limit: 200 * 1024 * 1024),
                  let checksum = release.asset(release.image + ".sha256", limit: 1024) else { continue }
            let notes = newer.compactMap { entry, number -> String? in
                guard number <= version, let text = entry.body?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty else { return nil }
                return "## Stoker \(entry.name)\n\n" + text
            }.joined(separator: "\n\n")
            return Self(release: release, beta: version.isBeta || release.prerelease,
                        notes: notes, image: image, checksum: checksum)
        }
        return nil
    }
}
