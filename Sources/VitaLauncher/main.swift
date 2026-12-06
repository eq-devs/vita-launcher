import AppKit

// `VitaLauncher --send <command>` posts a command to the running launcher and exits.
let arguments = CommandLine.arguments
if let i = arguments.firstIndex(of: "--send"), i + 1 < arguments.count {
    let cmd = arguments[(i + 1)...].joined(separator: " ")
    guard RemoteCommand(rawValue: arguments[i + 1]) != nil else {
        print("unknown command \(cmd); one of: \(RemoteCommand.allCases.map(\.rawValue).joined(separator: ", "))")
        exit(2)
    }
    DistributedNotificationCenter.default().postNotificationName(RemoteCommand.notification, object: cmd,
                                                                  userInfo: nil, deliverImmediately: true)
    exit(0)
}

if let i = arguments.firstIndex(of: "--headless"), i + 1 < arguments.count {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    let w = i + 3 < arguments.count ? Double(arguments[i + 2]) ?? 1920 : 1920
    let h = i + 3 < arguments.count ? Double(arguments[i + 3]) ?? 1080 : 1080
    exit(Headless.run(outDir: arguments[i + 1], size: CGSize(width: w, height: h)))
}

if let i = arguments.firstIndex(of: "--setup-shots"), i + 1 < arguments.count {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    exit(SetupShots.run(dir: arguments[i + 1]))
}

if let i = arguments.firstIndex(of: "--perf"), i + 1 < arguments.count {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    let w = i + 3 < arguments.count ? Double(arguments[i + 2]) ?? 1920 : 1920
    let h = i + 3 < arguments.count ? Double(arguments[i + 3]) ?? 1080 : 1080
    let rep = Int(ProcessInfo.processInfo.environment["VITA_REPEAT"] ?? "") ?? 1
    exit(Perf.run(outPath: arguments[i + 1], size: CGSize(width: w, height: h), repeatApps: rep))
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)       // Dock icon: click it to show the launcher
app.run()
