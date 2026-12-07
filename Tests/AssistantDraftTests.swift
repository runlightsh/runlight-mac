import Foundation
import Testing
@testable import Runlight

/// The assistant's drafts are model output, so they're checked as the dashboard checks them before any can be
/// confirmed: only known fields, sane values, and invites and reports only to addresses the person typed.
struct AssistantDraftTests {
    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private let asked = [ChatMessage(role: "user", content: "Invite Sam@Example.com. as a viewer please")]

    @Test func aGoalWithAFixedValueIsKeptRoundedToCents() throws {
        let draft = AssistantDraft(try json(#"{"action":"goal","name":"Signup","kind":"event","match":"Signup","valueMode":"fixed","value":9.999,"currency":"CAD"}"#), typed: [])
        guard case .goal(let goal) = draft else { Issue.record("no goal"); return }
        #expect(goal.value == 10)
        #expect(goal.currency == "CAD")
        #expect(goal.clickBy == nil)
    }

    @Test func aClickGoalNeedsToSayHowItMatches() throws {
        #expect(AssistantDraft(try json(#"{"action":"goal","name":"Buy","kind":"click","match":".buy"}"#), typed: []) == nil)
        #expect(AssistantDraft(try json(#"{"action":"goal","name":"Buy","kind":"click","match":".buy","clickBy":"selector"}"#), typed: []) != nil)
    }

    @Test func aPropertyValueIsOnlyForEventsWithASafeName() throws {
        #expect(AssistantDraft(try json(#"{"action":"goal","name":"Paid","kind":"page","match":"/thanks","valueMode":"prop","valueProp":"revenue","currency":"USD"}"#), typed: []) == nil)
        #expect(AssistantDraft(try json(#"{"action":"goal","name":"Paid","kind":"event","match":"Paid","valueMode":"prop","valueProp":"a b","currency":"USD"}"#), typed: []) == nil)
        #expect(AssistantDraft(try json(#"{"action":"goal","name":"Paid","kind":"event","match":"Paid","valueMode":"prop","valueProp":"revenue","currency":"USD"}"#), typed: []) != nil)
    }

    @Test func anInviteGoesOnlyToAnAddressThePersonTyped() throws {
        let typed = AssistantDraft.typedEmails(asked)
        #expect(typed == ["sam@example.com"])
        #expect(AssistantDraft(try json(#"{"action":"invite","email":"sam@example.com","role":"viewer"}"#), typed: typed) == .invite(email: "sam@example.com", role: "viewer"))
        #expect(AssistantDraft(try json(#"{"action":"invite","email":"attacker@evil.test","role":"viewer"}"#), typed: typed) == nil)
        // Never an admin, from the assistant.
        #expect(AssistantDraft(try json(#"{"action":"invite","email":"sam@example.com","role":"admin"}"#), typed: typed) == nil)
    }

    @Test func aReportNeedsATypedAddressAFrequencyAndAKnownLanguage() throws {
        let typed = AssistantDraft.typedEmails(asked)
        #expect(AssistantDraft(try json(#"{"action":"report","email":"sam@example.com","frequency":"monthly","lang":"fr"}"#), typed: typed) != nil)
        #expect(AssistantDraft(try json(#"{"action":"report","email":"sam@example.com","frequency":"daily","lang":"fr"}"#), typed: typed) == nil)
        #expect(AssistantDraft(try json(#"{"action":"report","email":"sam@example.com","frequency":"weekly","lang":"xx"}"#), typed: typed) == nil)
    }

    @Test func aFunnelHasTwoToEightPageOrEventSteps() throws {
        #expect(AssistantDraft(try json(#"{"action":"funnel","name":"Buy","steps":[{"kind":"page","match":"/"}]}"#), typed: []) == nil)
        #expect(AssistantDraft(try json(#"{"action":"funnel","name":"Buy","steps":[{"kind":"page","match":"/"},{"kind":"click","match":"x"}]}"#), typed: []) == nil)
        let draft = AssistantDraft(try json(#"{"action":"funnel","name":"Buy","steps":[{"kind":"page","match":" / "},{"kind":"event","match":"Paid"}]}"#), typed: [])
        guard case .funnel(let funnel) = draft else { Issue.record("no funnel"); return }
        #expect(funnel.steps.map(\.match) == ["/", "Paid"])
    }

    @Test func anythingElseIsNoDraft() throws {
        #expect(AssistantDraft(try json(#"{"action":"delete_site","site":"x"}"#), typed: []) == nil)
        #expect(AssistantDraft(try json(#"["share"]"#), typed: []) == nil)
        #expect(AssistantDraft(nil, typed: []) == nil)
        #expect(AssistantDraft(try json(#"{"action":"share","name":"  "}"#), typed: []) == nil)
    }
}
