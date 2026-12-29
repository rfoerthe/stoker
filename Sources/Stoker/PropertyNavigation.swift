import Foundation

/// The regular editor creates several controls per property. Stop counting as
/// soon as we know the form needs to show the hierarchy one level at a time.
enum PropertyLayout {
    case form, separateExtras, browser

    init(_ fields: Fields, knownKeys: Set<String>) {
        guard Self.needsNavigation(fields) else { self = .form; return }
        // Keep the specialised controls for normal job keys when only the
        // additional metadata is large. Always edit the full, original draft.
        let known = fields.filter { knownKeys.contains($0.key) }
        self = known.isEmpty || Self.needsNavigation(known) ? .browser : .separateExtras
    }

    static func needsNavigation(_ fields: Fields) -> Bool {
        var remaining = 200
        func fits(_ value: Any, depth: Int) -> Bool {
            guard depth <= 6 else { return false }
            if let map = value as? Fields {
                remaining -= map.count
                return remaining >= 0 && map.values.allSatisfy { fits($0, depth: depth + 1) }
            }
            if let list = value as? [Any] {
                remaining -= list.count
                return remaining >= 0 && list.allSatisfy { fits($0, depth: depth + 1) }
            }
            return true
        }
        return !fits(fields, depth: 0)
    }
}

/// Keep navigation independent of the draft. Re-resolve keys and indices
/// after edits, undo and external refreshes instead of retaining old values.
enum PropertyStep: Hashable {
    case key(String)
    case index(Int)

    var name: String {
        switch self {
        case .key(let name): return name
        case .index(let index): return "[\(index)]"
        }
    }

    func child(of value: Any) -> Any? {
        switch self {
        case .key(let key): return (value as? Fields)?[key]
        case .index(let index):
            guard let list = value as? [Any], list.indices.contains(index) else { return nil }
            return list[index]
        }
    }

    func replacingChild(in value: Any, with child: Any) -> Any? {
        switch self {
        case .key(let key):
            guard var map = value as? Fields, map[key] != nil else { return nil }
            map[key] = child
            return map
        case .index(let index):
            guard var list = value as? [Any], list.indices.contains(index) else { return nil }
            list[index] = child
            return list
        }
    }
}

struct PropertyLocation: Hashable {
    var path: [PropertyStep] = []

    func value(in root: Fields) -> Any? {
        var current: Any = root
        for step in path {
            guard let next = step.child(of: current) else { return nil }
            current = next
        }
        return current
    }

    func replacing(in root: Fields, with replacement: Any) -> Fields? {
        var parents: [Any] = []
        var current: Any = root
        for step in path {
            guard let next = step.child(of: current) else { return nil }
            parents.append(current)
            current = next
        }
        var result = replacement
        for (step, parent) in zip(path.reversed(), parents.reversed()) {
            guard let updated = step.replacingChild(in: parent, with: result) else { return nil }
            result = updated
        }
        return result as? Fields
    }
}
