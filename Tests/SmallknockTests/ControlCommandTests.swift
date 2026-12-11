import Foundation
import SmallknockShared
import Testing

/// The control commands against a disposable local server, never the user's socket.
struct ControlCommandTests {
    @Test func noListenerDoesNotClaimSuccess() {
        let box = Sandbox()
        #expect(box.run("list") == 1)
        #expect(box.printed.output.isEmpty)
        #expect(box.printed.errors.contains("not running"))
    }

    @Test func validListReturnsTheServerPayload() throws {
        let box = Sandbox()
        let payload: [String: Any] = ["ok": true, "asks": [["id": 17, "session": "fixture", "questions": [String]()]]]
        let app = FakeApp(directory: box.directory, behaviors: [.reply(FakeApp.line(payload))])
        let status = box.run("list")
        app.finish()
        #expect(status == 0)
        #expect(app.received.count == 1)
        #expect(app.received[0]["ctl"] as? String == "list")
        let printed = try #require(JSONSerialization.jsonObject(with: Data(box.printed.output.utf8)) as? [String: Any])
        #expect(NSDictionary(dictionary: printed).isEqual(to: payload))
        #expect(box.printed.errors.isEmpty)
    }

    @Test func listWithoutConfirmationIsFailure() {
        let box = Sandbox()
        let app = FakeApp(directory: box.directory, behaviors: [.reply(Data("{\"asks\":[]}\n".utf8))])
        #expect(box.run("list") == 1)
        app.finish()
        #expect(box.printed.output.isEmpty)
        #expect(box.printed.errors.contains("did not confirm"))
    }

    @Test func explicitRejectionExitsNonzeroAndKeepsTheErrorPayload() throws {
        let box = Sandbox()
        let payload: [String: Any] = ["ok": false, "error": "Question is no longer waiting"]
        let app = FakeApp(directory: box.directory, behaviors: [.reply(FakeApp.line(payload))])
        #expect(box.run("answer", "17", #"{"Proceed?":"Yes"}"#) == 1)
        app.finish()
        let sent = try #require(app.received.first)
        #expect(sent["ctl"] as? String == "answer")
        #expect(sent["id"] as? Int == 17)
        #expect(sent["answers"] as? [String: String] == ["Proceed?": "Yes"])
        #expect(box.printed.output.contains("no longer waiting"))
    }

    @Test(arguments: ["key", "open", "settings"])
    func successRequiresAPositiveConfirmation(command: String) {
        let box = Sandbox()
        let app = FakeApp(directory: box.directory, behaviors: [.reply(Data("{\"ok\":true}\n".utf8))])
        let status = command == "key" ? box.run("key", "preview") : box.run(command)
        app.finish()
        #expect(status == 0)
        #expect(app.received[0]["ctl"] as? String == "key")
        #expect(app.received[0]["arg"] as? String == (command == "key" ? "preview" : command))
    }

    @Test(arguments: [nil, "{\"ok\":true}"])
    func endOfFileWithoutConfirmationIsFailure(response: String?) {
        let box = Sandbox()
        let app = FakeApp(directory: box.directory, behaviors: [.reply(response.map { Data($0.utf8) })])
        #expect(box.run("answer", "17", #"{"Proceed?":"Yes"}"#) == 1)
        app.finish()
        #expect(app.received.count == 1)
        #expect(box.printed.output.isEmpty)
        #expect(box.printed.errors.contains("did not confirm"))
    }

    @Test(arguments: ["not JSON\n", "[]\n", "{}\n", "{\"ok\":\"yes\"}\n", "{\"ok\":null}\n", "{\"asks\":[]}\n"])
    func malformedOrUnrelatedReplyIsFailure(response: String) {
        let box = Sandbox()
        let app = FakeApp(directory: box.directory, behaviors: [.reply(Data(response.utf8))])
        #expect(box.run("key", "preview") == 1)
        app.finish()
        #expect(box.printed.output.isEmpty)
        #expect(box.printed.errors.contains("before retrying an answer"))
    }

    @Test(arguments: ["{\"ok\":1}\n", "{\"ok\":0}\n"])
    func numericOkIsNotABooleanConfirmation(response: String) {
        let box = Sandbox()
        let app = FakeApp(directory: box.directory, behaviors: [.reply(Data(response.utf8))])
        #expect(box.run("key", "preview") == 1)
        app.finish()
        #expect(box.printed.output.isEmpty)
        #expect(box.printed.errors.contains("invalid confirmation"))
    }

    @Test func failedWriteDoesNotClaimSuccess() throws {
        let box = Sandbox()
        let app = FakeApp(directory: box.directory, behaviors: [.closeBeforeRead])
        // Far larger than the peer's receive buffer.
        let answers = try String(decoding: JSONSerialization.data(withJSONObject: ["Proceed?": String(repeating: "x", count: 96 * 1024)]), as: UTF8.self)
        #expect(box.run("answer", "17", answers) == 1)
        app.finish()
        #expect(box.printed.output.isEmpty)
        #expect(box.printed.errors.contains("Could not send"))
    }

    @Test func answerRejectsBadArgumentsBeforeConnecting() {
        let box = Sandbox()
        #expect(box.run("answer", "x", "{}") == 2)
        #expect(box.run("answer", "17") == 2)
        #expect(box.run("answer", "17", #"{"Q":1}"#) == 2)
        #expect(box.run("answer", "17", "{}") == 2)
        #expect(box.run("key") == 2)
        #expect(box.run("list", "extra") == 2)
    }

    @Test func aBareAnswerBecomesTheOnlyQuestionsOption() {
        let list: [String: Any] = ["ok": true, "asks": [
            ["id": 3, "questions": ["Proceed?"], "options": [["Yes", "No"]]],
            ["id": 4, "questions": ["A?", "B?"], "options": [["x"], ["y"]]],
        ]]
        for (given, expected) in [("2", "No"), ("yes", "Yes"), ("Maybe later", "Maybe later")] {
            let box = Sandbox()
            let app = FakeApp(directory: box.directory, behaviors: [
                .reply(FakeApp.line(list)), .reply(FakeApp.line(["ok": true, "status": "sent"])),
            ])
            #expect(box.run("answer", "3", given) == 0)
            app.finish()
            #expect(app.received[1]["answers"] as? [String: String] == ["Proceed?": expected])
        }
        let box = Sandbox()
        let app = FakeApp(directory: box.directory, behaviors: [.reply(FakeApp.line(list))])
        #expect(box.run("answer", "4", "1") == 1)
        app.finish()
        #expect(box.printed.errors.contains("2 questions"))
        #expect(app.received.count == 1)
    }
}
