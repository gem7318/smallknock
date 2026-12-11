import Foundation
import SmallknockCLI
import SmallknockShared
import Testing

struct HooksAndLinkCommandTests {
    @Test func installStatusAndRemoveRoundTrip() throws {
        let box = Sandbox()
        try box.installFakeApp()
        #expect(box.run("hooks", "status") == 1)
        #expect(box.run("hooks", "install") == 0)
        #expect(box.printed.output.contains("Added SmallKnock hooks in \(box.settingsPath)"))
        #expect(box.run("hooks", "status") == 0)
        #expect(box.printed.output.contains("Hook configuration: Configured"))
        #expect(box.run("hooks", "install") == 0)
        #expect(box.printed.output.contains("already configured"))
        #expect(box.run("hooks", "remove") == 0)
        #expect(box.printed.output.contains("Removed SmallKnock hooks"))
        #expect(box.run("hooks", "remove") == 0)
        #expect(box.printed.output.contains("No SmallKnock hooks to remove"))
        let text = try String(contentsOfFile: box.settingsPath, encoding: .utf8)
        #expect(!text.contains("smallknock-hook"))
    }

    @Test func installUsesTheSiblingHookInTheCommand() throws {
        let box = Sandbox()
        try box.installFakeApp()
        #expect(box.run("hooks", "install") == 0)
        let settings = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: box.settingsPath))) as? [String: Any])
        let stop = try #require(((settings["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])?.first)
        let hook = try #require((stop["hooks"] as? [[String: Any]])?.first)
        #expect(hook["command"] as? String == HookSettings.shellQuote(box.hookPath))
        #expect(hook["timeout"] as? Int == 86400)
    }

    @Test func installWithoutTheHookOrItsDefinitionsFailsWithoutWriting() throws {
        let box = Sandbox()
        #expect(box.run("hooks", "install") == 1)
        #expect(box.printed.errors.contains("SmallKnock could not update hooks"))
        #expect(!FileManager.default.fileExists(atPath: box.settingsPath))
        try box.installFakeApp()
        try FileManager.default.removeItem(atPath: box.eventsPath)
        #expect(box.run("hooks", "install") == 1)
        #expect(!FileManager.default.fileExists(atPath: box.settingsPath))
    }

    @Test func brokenSettingsFailWithoutATraceback() throws {
        let box = Sandbox()
        try box.installFakeApp()
        try FileManager.default.createDirectory(atPath: (box.settingsPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data("not JSON".utf8).write(to: URL(fileURLWithPath: box.settingsPath))
        #expect(box.run("hooks", "install") == 1)
        #expect(box.printed.errors.contains("not valid JSON"))
        #expect(try String(contentsOfFile: box.settingsPath, encoding: .utf8) == "not JSON")
    }

    @Test func badHooksArgumentsAreUsageErrors() {
        let box = Sandbox()
        #expect(box.run("hooks") == 2)
        #expect(box.run("hooks", "--remove") == 2)
        #expect(box.run("hooks", "install", "extra") == 2)
        #expect(box.run("frobnicate") == 2)
        #expect(box.printed.errors.contains("usage: smallknock hooks"))
    }

    @Test func helpAndNoArgumentsPrintUsage() {
        for arguments in [[], ["help"], ["--help"]] {
            let box = Sandbox()
            #expect(SmallknockCommand.run(arguments, environment: box.environment) == 0)
            #expect(box.printed.output.contains("hooks install|remove|status"))
            #expect(box.printed.output.contains("config keys: width, max-height, layout"))
        }
    }

    // MARK: link

    @Test func linkUsesThePreferredDirectoryWhenWritable() throws {
        let box = Sandbox()
        try FileManager.default.createDirectory(atPath: box.preferredLinkDirectory, withIntermediateDirectories: true)
        box.searchPath = box.preferredLinkDirectory + ":/usr/bin"
        #expect(box.run("link") == 0)
        let link = box.preferredLinkDirectory + "/smallknock"
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == box.environment.executablePath)
        #expect(!box.printed.output.contains("PATH"))
        // Repeating is harmless and says so.
        #expect(box.run("link") == 0)
        #expect(box.printed.output.contains("already points at"))
    }

    @Test func linkFallsBackToCreatingTheUserDirectoryAndHintsAtPATH() throws {
        let box = Sandbox()
        #expect(box.run("link") == 0)
        let link = box.fallbackLinkDirectory + "/smallknock"
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == box.environment.executablePath)
        #expect(box.printed.output.contains("is not on your PATH"))
        #expect(box.printed.output.contains("export PATH=\"\(box.fallbackLinkDirectory):$PATH\""))
    }

    @Test func linkReplacesAStaleLinkButNeverARealFile() throws {
        let box = Sandbox()
        try FileManager.default.createDirectory(atPath: box.preferredLinkDirectory, withIntermediateDirectories: true)
        let link = box.preferredLinkDirectory + "/smallknock"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "/old/place")
        #expect(box.run("link") == 0)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == box.environment.executablePath)
        try FileManager.default.removeItem(atPath: link)
        try Data("mine".utf8).write(to: URL(fileURLWithPath: link))
        #expect(box.run("link") == 1)
        #expect(box.printed.errors.contains("not a link"))
        #expect(try String(contentsOfFile: link, encoding: .utf8) == "mine")
    }
}
