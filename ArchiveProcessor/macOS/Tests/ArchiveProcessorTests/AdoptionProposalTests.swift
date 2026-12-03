import ArchiveCore
import ProcessorCore
import XCTest

final class AdoptionProposalTests: XCTestCase {
    private func propose(_ raw: [String], label: Int? = nil,
                         preset: AdoptionManifest.ColourPreset = .redBoxPurpleFolder)
        -> (AdoptionManifest.Proposal, [AdoptionManifest.Reason]) {
        var review: [AdoptionManifest.Reason] = []
        let proposal = AdoptionProposalRules.proposal(
            from: DocumentTags.parse(raw: raw, labelNumber: label, colours: preset.colours),
            colours: preset, review: &review)
        return (proposal, review)
    }

    func testBareColourWordsProposeItemTypeWithoutBecomingSubjects() {
        let (red, redReview) = propose(["Red", "Speeches"])
        XCTAssertEqual(red.itemType?.value, "box")
        XCTAssertEqual(red.itemType?.rule, "colour-word:red-box-purple-folder")
        XCTAssertEqual(red.itemType?.evidence, "text tag Red")
        XCTAssertNil(red.colour)
        XCTAssertEqual(red.subjects, ["Speeches"])
        XCTAssertTrue(redReview.isEmpty)

        let (purple, purpleReview) = propose(["Purple"])
        XCTAssertEqual(purple.itemType?.value, "folder")
        XCTAssertEqual(purple.itemType?.evidence, "text tag Purple")
        XCTAssertTrue(purple.subjects.isEmpty)
        XCTAssertTrue(purpleReview.isEmpty)
    }

    func testColourWordAgreementAndConflicts() {
        let (agree, agreeReview) = propose(["Red", "Box"])
        XCTAssertEqual(agree.itemType?.value, "box")
        XCTAssertEqual(agree.itemType?.rule, "tag")
        XCTAssertTrue(agreeReview.isEmpty)
        XCTAssertTrue(agree.subjects.isEmpty)

        let (againstTag, againstTagReview) = propose(["Purple", "Box"])
        XCTAssertEqual(againstTag.itemType?.value, "box")
        XCTAssertEqual(againstTagReview, [.typeConflict])
        XCTAssertEqual(againstTag.subjects, ["Purple"])

        let (againstLabel, againstLabelReview) = propose(["Red", "Purple"], label: FinderLabel.purple.rawValue)
        XCTAssertEqual(againstLabel.itemType?.value, "folder")
        XCTAssertEqual(againstLabel.itemType?.rule, "colour:red-box-purple-folder")
        XCTAssertEqual(againstLabelReview, [.typeConflict])
        XCTAssertEqual(againstLabel.subjects, ["Red"])

        let (both, bothReview) = propose(["Red", "Purple"])
        XCTAssertNil(both.itemType)
        XCTAssertEqual(bothReview, [.typeConflict])
        XCTAssertEqual(both.subjects, ["Red", "Purple"])
    }

    func testFinderLabelInteractionSpellingAndPresetNone() {
        let (otherLabel, otherReview) = propose(["Red"], label: FinderLabel.green.rawValue)
        XCTAssertEqual(otherLabel.itemType?.rule, "colour-word:red-box-purple-folder")
        XCTAssertEqual(otherLabel.colour?.value, "green")
        XCTAssertTrue(otherLabel.subjects.isEmpty)
        XCTAssertTrue(otherReview.isEmpty)

        let (ownLabel, ownReview) = propose(["Red"], label: FinderLabel.red.rawValue)
        XCTAssertEqual(ownLabel.itemType?.rule, "colour:red-box-purple-folder")
        XCTAssertTrue(ownReview.isEmpty)

        let (spelled, spelledReview) = propose(["red", "RED", "Red Scare"])
        XCTAssertNil(spelled.itemType)
        XCTAssertEqual(spelled.subjects, ["red", "RED", "Red Scare"])
        XCTAssertTrue(spelledReview.isEmpty)

        let (off, offReview) = propose(["Red", "Purple"], preset: .none)
        XCTAssertNil(off.itemType)
        XCTAssertEqual(off.subjects, ["Red", "Purple"])
        XCTAssertTrue(offReview.isEmpty)
    }
}
