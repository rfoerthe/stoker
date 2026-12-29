import XCTest
@testable import Stoker

final class AssistantSuggestionTests: XCTestCase {
    private func questions(findings: Bool, readOnly: Bool) -> [SuggestionGroup.Question] {
        SuggestionGroup.all(hasFindings: findings, readOnly: readOnly).flatMap(\.questions)
    }

    func testEveryVariantFillsThreeEqualColumns() {
        for findings in [true, false] {
            for readOnly in [true, false] {
                let groups = SuggestionGroup.all(hasFindings: findings, readOnly: readOnly)
                XCTAssertEqual(groups.map(\.questions.count), [4, 4, 4])
                XCTAssertEqual(Set(questions(findings: findings, readOnly: readOnly).map(\.id)).count, 12)
            }
        }
    }

    func testValidationQuestionNeedsFindings() {
        let text = L("Wie kann ich die Prüfhinweise beheben?", "How can I resolve these validation issues?")
        XCTAssertTrue(questions(findings: true, readOnly: false).contains { $0.text == text })
        XCTAssertFalse(questions(findings: false, readOnly: false).contains { $0.text == text })
    }

    func testProtectedServicesGetNoQuestionsAboutChanges() {
        XCTAssertEqual(SuggestionGroup.all(hasFindings: false, readOnly: true).map(\.id), ["understand", "check", "explore"])
        XCTAssertEqual(SuggestionGroup.all(hasFindings: false, readOnly: false).map(\.id), ["understand", "check", "change"])
    }
}
