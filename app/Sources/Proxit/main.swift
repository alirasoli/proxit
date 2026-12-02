import AppKit

if let index = CommandLine.arguments.firstIndex(of: "--render-ui"),
   index + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[index + 1]
    let section = CommandLine.arguments.count > index + 2 ? CommandLine.arguments[index + 2] : "overview"
    let appearance = CommandLine.arguments.count > index + 3 ? CommandLine.arguments[index + 3] : "dark"
    renderUI(path: path, section: section, appearance: appearance)
    exit(0)
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
