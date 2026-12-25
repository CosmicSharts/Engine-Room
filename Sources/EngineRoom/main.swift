import AppKit

let app = NSApplication.shared
if let i = CommandLine.arguments.firstIndex(of: "--icon"), i + 1 < CommandLine.arguments.count { Renderer.icon(CommandLine.arguments[i + 1]); exit(0) }
if CommandLine.arguments.contains("--render") || CommandLine.arguments.contains("--bench") {
    Stopwatch.on = CommandLine.arguments.contains("--bench"); Stopwatch.mark("main begins")
    app.setActivationPolicy(Stopwatch.on ? .accessory : .prohibited)
    let r = Renderer(); r.run(); app.run()
} else {
    let d = AppDelegate(); app.delegate = d; app.setActivationPolicy(.regular); app.run()
}
