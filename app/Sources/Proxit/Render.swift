import AppKit
import SwiftUI

func renderUI(path: String, section: String, appearance: String) {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    app.appearance = NSAppearance(named: appearance == "light" ? .aqua : .darkAqua)

    let model = AppModel.demo()
    if section == "rules-big" {
        model.section = .rules
        let domains = [
            "*.octavestreaming.com", "*.protonvpn.com", "*.windscribe.com", "*.github.com",
            "*.githubassets.com", "*.x.com", "*.youtube.com", "*.twimg.com",
            "*.internals-for-interns.com", "*.whatismyipaddress.com", "*.mpay.cards",
            "*.notion.so", "*.notion.com", "*.splunkcloud.com", "*.soundcloud.com",
            "*.supacode.sh", "*.exa.ai", "*.google.com", "whatismyipaddress.com",
            "*.anoma.ly", "*.opencode.ai", "*.docker.io", "*.docker.com", "*.google",
            "*.imdb.com", "*.awswaf.com", "ip.wtf",
        ]
        if !model.config.rules.isEmpty {
            model.config.rules[0].domains = domains
            model.selectedRuleId = model.config.rules[0].id
        }
    } else {
        model.section = Section(rawValue: section) ?? .overview
    }

    let hosting = NSHostingView(rootView: RootView(model: model))
    hosting.frame = NSRect(x: 0, y: 0, width: 1120, height: 760)
    hosting.appearance = app.appearance

    let window = NSWindow(
        contentRect: hosting.frame,
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.contentView = hosting
    window.appearance = app.appearance
    window.setFrame(hosting.frame, display: true)
    window.orderFrontRegardless()

    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    hosting.layoutSubtreeIfNeeded()
    hosting.display()

    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
        FileHandle.standardError.write(Data("could not create bitmap\n".utf8))
        return
    }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write(Data("could not encode png\n".utf8))
        return
    }
    do {
        try data.write(to: URL(fileURLWithPath: path))
    } catch {
        FileHandle.standardError.write(Data("write failed: \(error)\n".utf8))
    }
}
