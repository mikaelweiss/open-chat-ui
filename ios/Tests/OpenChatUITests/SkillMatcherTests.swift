import Foundation
import Testing
@testable import OpenChatUI

@Suite("SkillMatcher")
struct SkillMatcherTests {
    private let skills = [
        ChatSkill(id: "a", name: "Deep Research", summary: "Searches many sources", instructions: ""),
        ChatSkill(id: "b", name: "Slack GIF creator", summary: "Makes animated GIFs", instructions: "")
    ]

    @Test("A slash token at the end of the draft is the query; anything else is not", arguments: [
        ("/", ""), ("/dee", "dee"), ("Write this /slack", "slack"), ("Hello", nil), ("a/b", nil), ("/deep research", nil)
    ])
    func slashQuery(draft: String, expected: String?) {
        #expect(SkillMatcher.slashQuery(in: draft) == expected)
    }

    @Test("Matches by slug, name, or description, ignoring a leading slash")
    func matches() {
        #expect(SkillMatcher.matches("", in: skills).map(\.id) == ["a", "b"])
        #expect(SkillMatcher.matches("/deep-re", in: skills).map(\.id) == ["a"])
        #expect(SkillMatcher.matches("gifs", in: skills).map(\.id) == ["b"])
    }
}
