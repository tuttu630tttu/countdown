import Testing
import Foundation
@testable import CountdownCore

@Suite struct HelpTests {
    private func help(_ text: String, library: AutomationLibrary = AutomationLibrary()) throws -> HelpTopic?? {
        guard case .help(let topic) = try TimerRequest.resolve(text, previous: nil, library: library) else { return nil }
        return .some(topic)
    }

    @Test func helpAloneOpensTheUsageWindowAtTheTop() throws {
        #expect(try help("help") == .some(nil))
        #expect(try help("  help  ") == .some(nil))
    }

    @Test func aTopicNameOpensItsSection() throws {
        #expect(try help("help every") == .some(.every))
        #expect(try help("help hourly") == .some(.every))
        #expect(try help("help time") == .some(.time))
        #expect(try help("help format") == .some(.format))
        for topic in HelpTopic.all {
            for name in topic.names { #expect(try help("help \(name)") == .some(topic), "Unexpected topic: \(name)") }
        }
    }

    @Test func unknownTopicsAndOptionsAreErrors() {
        #expect(throws: HelpError.unknownTopic("Every")) { try help("help Every") }
        #expect(throws: HelpError.unknownTopic("every 30m")) { try help("help every 30m") }
        #expect(throws: CommandInputError.unknownOption(command: "help", option: "-c")) { try help("help -c 3") }
        #expect(HelpError.unknownTopic("x").localizedDescription.contains("every"))
    }

    @Test func helpIsAnExactCommandWord() throws {
        for text in ["Help", "HELP", "helps", "ｈｅｌｐ"] {
            #expect(try CommandInput.parse(text).command == nil, "Unexpected command: \(text)")
        }
        #expect(CommandInput.conflictingCommand(forName: "help me") == .help)
    }

    @Test func helpWinsOverAnAutomationWithTheSameName() throws {
        let library = AutomationLibrary(automations: [
            AutomationDefinition(name: "help", steps: [AutomationStep(label: "作業", duration: "25m")])
        ])
        #expect(try help("help", library: library) == .some(nil))
    }

    @Test func topicNamesComplete() {
        #expect(CommandInput.completion(for: "hel") == "help")
        #expect(CommandInput.completion(for: "help ev") == "help every")
        #expect(CommandInput.completion(for: "help a") == "help automation")
        #expect(CommandInput.completion(for: "help every") == nil)
        #expect(CommandInput.completion(for: "help ") == nil)
        #expect(CommandInput.completion(for: "help x") == nil)
        #expect(CommandInput.completion(for: "every 3") == nil)
    }

    @Test func topicNamesAreUnique() {
        let names = HelpTopic.all.flatMap(\.names)
        #expect(Set(names).count == names.count)
    }

    @Test func theInvalidInputErrorPointsToHelp() {
        #expect(TimeInputError.invalid.localizedDescription.contains("help"))
    }
}
