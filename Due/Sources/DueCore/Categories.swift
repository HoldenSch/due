import Foundation

/// A category is its name. The user's own list (names, what belongs in each, colors) lives in `CategoryRegistry`.
/// It encodes as a plain string, so data saved when this was a fixed enum still loads.
public struct Category: Hashable, Sendable, Identifiable, Codable {
    public var rawValue: String
    public var id: String { rawValue }
    public init(_ name: String) { rawValue = name }
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let cs2680 = Category("CS2680")
    public static let recruiting = Category("Recruiting")
    public static let personal = Category("Personal")

    /// The categories the user has set up, in order.
    public static var allCases: [Category] { CategoryRegistry.shared.specs.map { Category($0.name) } }

    /// Matches a name case-insensitively; anything unknown goes to the user's catch-all category.
    public static func from(_ s: String?) -> Category {
        guard let s = s?.trimmingCharacters(in: .whitespaces).lowercased(), !s.isEmpty else { return CategoryRegistry.shared.fallback }
        return allCases.first { $0.rawValue.lowercased() == s } ?? CategoryRegistry.shared.fallback
    }

    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
}

/// One category the user defined: a name, what belongs in it (sent to the model), and a color slot.
public struct CategorySpec: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    public var hint: String
    public var colorIndex: Int
    public var id: String { name }
    public init(_ name: String, _ hint: String, _ colorIndex: Int) { self.name = name; self.hint = hint; self.colorIndex = colorIndex }
}

/// The current category list, shared by the parser (prompt and schema), the evaluator and the UI.
public final class CategoryRegistry: @unchecked Sendable {
    public static let shared = CategoryRegistry()
    public static let maxCount = 6

    /// The original three. With exactly these the prompt is byte-identical to the one all evaluations used.
    public static let defaultSpecs: [CategorySpec] = [
        CategorySpec("CS2680", "assignments, lectures, office hours, project", 0),
        CategorySpec("Recruiting", "jobs, internships, interviews, networking", 1),
        CategorySpec("Personal", "everything else", 2),
    ]

    private let lock = NSLock()
    private var _specs = CategoryRegistry.defaultSpecs
    private var _fallbackName = "Personal"

    public var specs: [CategorySpec] {
        get { lock.lock(); defer { lock.unlock() }; return _specs }
        set { lock.lock(); _specs = newValue.isEmpty ? CategoryRegistry.defaultSpecs : Array(newValue.prefix(CategoryRegistry.maxCount)); lock.unlock() }
    }
    /// Where a model answer that matches nothing is filed ("everything else").
    public var fallbackName: String {
        get { lock.lock(); defer { lock.unlock() }; return _fallbackName }
        set { lock.lock(); _fallbackName = newValue; lock.unlock() }
    }
    public var fallback: Category {
        let s = specs
        return Category(s.contains { $0.name == fallbackName } ? fallbackName : (s.last?.name ?? "Personal"))
    }
    public var names: [String] { specs.map(\.name) }
    /// True while the list is the built-in one, so the shipped prompt and the on-device enum stay in use.
    public var isDefault: Bool { specs.map { [$0.name, $0.hint] } == CategoryRegistry.defaultSpecs.map { [$0.name, $0.hint] } && fallback.rawValue == "Personal" }
    public func reset() { specs = CategoryRegistry.defaultSpecs; fallbackName = "Personal" }
}
