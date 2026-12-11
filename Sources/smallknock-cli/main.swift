// The `smallknock` command: installs and checks the Claude Code hooks, reads and answers questions in
// the running app, and changes its stored settings. The work is in SmallknockCLI.
import Foundation
import SmallknockCLI

exit(SmallknockCommand.run(Array(CommandLine.arguments.dropFirst()), environment: .live()))
