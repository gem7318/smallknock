import Foundation
import SmallknockShared
import Testing

struct ClaudeInstructionsCommandTests {
    private let block = "\(ClaudeInstructions.beginMarker)\n\(ClaudeInstructions.line)\n\(ClaudeInstructions.endMarker)\n"

    private func write(_ text: String, to box: Sandbox) throws {
        try FileManager.default.createDirectory(atPath: (box.claudeMDPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: box.claudeMDPath))
    }

    private func read(_ box: Sandbox) throws -> String {
        try String(contentsOfFile: box.claudeMDPath, encoding: .utf8)
    }

    @Test func flagAddsToAMissingFileAndCreatesTheFolder() throws {
        let box = Sandbox()
        try box.installFakeApp()
        #expect(box.run("hooks", "install", "--claude-md") == 0)
        #expect(try read(box) == block)
        #expect(box.printed.output.contains("Added the AskUserQuestion line to \(box.claudeMDPath)"))
        #expect(box.prompts.output.isEmpty)
    }

    @Test func addAppendsAfterABlankLineAndKeepsABackup() throws {
        let box = Sandbox()
        try box.installFakeApp()
        try write("# Mine\n\nKeep this.", to: box)
        #expect(box.run("hooks", "install", "--claude-md") == 0)
        #expect(try read(box) == "# Mine\n\nKeep this.\n\n" + block)
        #expect(try String(contentsOfFile: box.claudeMDPath + ".smallknock-backup", encoding: .utf8) == "# Mine\n\nKeep this.")
    }

    @Test func alreadyPresentChangesNothing() throws {
        let box = Sandbox()
        try box.installFakeApp()
        let text = "# Mine\n\n" + block + "\nAfter.\n"
        try write(text, to: box)
        #expect(box.run("hooks", "install", "--claude-md") == 0)
        #expect(box.printed.output.contains("already in \(box.claudeMDPath)"))
        #expect(try read(box) == text)
        #expect(!FileManager.default.fileExists(atPath: box.claudeMDPath + ".smallknock-backup"))
    }

    @Test func removeTakesOutTheBlockAndItsBlankLineLeavingTheRestIdentical() throws {
        let box = Sandbox()
        try box.installFakeApp()
        let original = "# Mine\n\nKeep this.\n"
        try write(original, to: box)
        #expect(box.run("hooks", "install", "--claude-md") == 0)
        #expect(box.run("hooks", "remove") == 0)
        #expect(try read(box) == original)
        #expect(box.printed.output.contains("Removed the AskUserQuestion line from \(box.claudeMDPath)"))
        // Text after the block survives too.
        try write("A\n\n" + block + "\nB\n", to: box)
        #expect(box.run("hooks", "remove") == 0)
        #expect(try read(box) == "A\n\nB\n")
    }

    @Test func removeWhenAbsentOrMissingDoesNothing() throws {
        let box = Sandbox()
        #expect(box.run("hooks", "remove") == 0)
        #expect(box.printed.output.contains("No AskUserQuestion line to remove"))
        #expect(!FileManager.default.fileExists(atPath: box.claudeMDPath))
        try write("Only mine.\n", to: box)
        #expect(box.run("hooks", "remove") == 0)
        #expect(try read(box) == "Only mine.\n")
        #expect(!FileManager.default.fileExists(atPath: box.claudeMDPath + ".smallknock-backup"))
    }

    @Test func withoutATerminalInstallNeitherPromptsNorAdds() throws {
        let box = Sandbox()
        try box.installFakeApp()
        #expect(box.run("hooks", "install") == 0)
        #expect(box.prompts.output.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: box.claudeMDPath))
        #expect(box.printed.output.contains("smallknock hooks install --claude-md"))
    }

    @Test func noFlagSkipsWithoutAsking() throws {
        let box = Sandbox()
        try box.installFakeApp()
        box.interactive = true
        #expect(box.run("hooks", "install", "--no-claude-md") == 0)
        #expect(box.prompts.output.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: box.claudeMDPath))
    }

    @Test func theTerminalPromptTakesEnterAsYesAndNAsNo() throws {
        let yes = Sandbox()
        try yes.installFakeApp()
        yes.interactive = true
        yes.typed = [""]
        #expect(yes.run("hooks", "install") == 0)
        #expect(yes.prompts.output == "Add a line to ~/.claude/CLAUDE.md asking sessions to use AskUserQuestion? [Y/n] ")
        #expect(try read(yes) == block)

        let no = Sandbox()
        try no.installFakeApp()
        no.interactive = true
        no.typed = ["n"]
        #expect(no.run("hooks", "install") == 0)
        #expect(!FileManager.default.fileExists(atPath: no.claudeMDPath))
    }

    @Test func bothFlagsOrFlagsOnOtherVerbsAreUsageErrors() {
        let box = Sandbox()
        #expect(box.run("hooks", "install", "--claude-md", "--no-claude-md") == 2)
        #expect(box.run("hooks", "remove", "--claude-md") == 2)
        #expect(box.run("hooks", "install", "--bogus") == 2)
    }

    @Test func hooksFailureLeavesTheFileAlone() {
        let box = Sandbox()
        #expect(box.run("hooks", "install", "--claude-md") == 1)
        #expect(!FileManager.default.fileExists(atPath: box.claudeMDPath))
    }
}
