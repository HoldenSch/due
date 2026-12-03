import XCTest
@testable import DueCore

@MainActor
final class CategoryTests: XCTestCase {
    override func tearDown() { CategoryRegistry.shared.reset() }

    func testDefaultPromptAndSchemaAreUnchanged() {
        let p = Parser(llm: MockLLM(), config: LLMConfig(apiKey: "x"))
        XCTAssertEqual(p.effectivePrompt(), Parser.basePrompt)
        XCTAssertTrue(p.effectivePrompt().contains("CS2680 is this course"))
        let cats = ((Parser.makeSchema()["properties"] as? [String: Any])?["category"] as? [String: Any])?["enum"] as? [String]
        XCTAssertEqual(cats, ["CS2680", "Recruiting", "Personal"])
    }

    func testCustomCategoriesRewriteThePromptSchemaAndFallback() {
        CategoryRegistry.shared.specs = [CategorySpec("Work", "client calls, invoices, deadlines", 0), CategorySpec("Family", "kids, school, relatives", 1), CategorySpec("Home", "chores and errands", 2)]
        CategoryRegistry.shared.fallbackName = "Home"
        let p = Parser(llm: MockLLM(), config: LLMConfig(apiKey: "x"))
        let prompt = p.effectivePrompt()
        XCTAssertFalse(prompt.contains("CS2680 is this course"))
        XCTAssertTrue(prompt.contains("Work (client calls, invoices, deadlines), Family (kids, school, relatives), Home (chores and errands; also anything that fits no other category)"))
        XCTAssertTrue(prompt.contains("\"category\":\"Home\""), "the few-shot examples use the user's names")
        XCTAssertFalse(prompt.contains("\"category\":\"Recruiting\""))
        let cats = ((Parser.makeSchema()["properties"] as? [String: Any])?["category"] as? [String: Any])?["enum"] as? [String]
        XCTAssertEqual(cats, ["Work", "Family", "Home"])
        XCTAssertEqual(Category.from("family"), Category("Family"))
        XCTAssertEqual(Category.from("Recruiting"), Category("Home"), "an unknown name is filed under the catch-all")
        XCTAssertEqual(Category.from(nil), Category("Home"))
    }

    func testCategoriesEncodeAsPlainStringsSoOldDataLoads() throws {
        let item = Item(title: "x", category: .recruiting, kind: .ongoing)
        let json = String(data: try JSONEncoder().encode(item), encoding: .utf8)!
        XCTAssertTrue(json.contains("\"category\":\"Recruiting\""), json)
        let back = try JSONDecoder().decode(Item.self, from: Data(json.utf8))
        XCTAssertEqual(back.category, .recruiting)
    }

    func testParserFilesAnswersUnderTheUsersCategories() async throws {
        CategoryRegistry.shared.specs = [CategorySpec("Work", "client calls", 0), CategorySpec("Home", "everything else", 1)]
        CategoryRegistry.shared.fallbackName = "Home"
        let llm = MockLLM(); llm.byInput["call acme thurs 11am"] = fields("Call Acme", cat: "Work", kind: "timed", event: true, date: "thurs", time: "11am")
        llm.byInput["buy milk"] = fields("Buy milk", cat: "Errands", kind: "ongoing")
        let p = Parser(llm: llm, config: LLMConfig(apiKey: "x"))
        let a = p.makeItem(try await p.parse("call acme thurs 11am", now: Date(timeIntervalSince1970: 1_796_000_000), timeZone: TimeZone(identifier: "UTC")!))
        XCTAssertEqual(a.category, Category("Work"))
        let b = p.makeItem(try await p.parse("buy milk", now: Date(), timeZone: TimeZone(identifier: "UTC")!))
        XCTAssertEqual(b.category, Category("Home"))
    }

    func testRenameAndDeleteMoveItemsAndMemory() async throws {
        let store = ItemStore(directory: nil)
        _ = await store.add(Item(title: "a", category: .cs2680, kind: .ongoing))
        _ = await store.add(Item(title: "b", category: .personal, kind: .ongoing))
        store.memory.record([Correction(input: "x", field: "category", from: "Personal", to: "CS2680", category: .cs2680, isEvent: false)])
        store.memory.add(rule: Rule(text: "CS2680 events last 30 min", category: .cs2680, isEvent: true, remindersMin: nil, durationMin: 30))
        await store.reassign(from: .cs2680, to: Category("Systems"))
        XCTAssertEqual(store.items.map(\.category.rawValue), ["Systems", "Personal"])
        XCTAssertEqual(store.memory.state.corrections.first?.category, Category("Systems"))
        XCTAssertEqual(store.memory.rules.first?.text, "Systems events last 30 min")
    }
}
