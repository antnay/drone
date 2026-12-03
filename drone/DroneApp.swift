//
//  DroneApp.swift
//  drone
//
//  Created by Anthony on 9/4/25.
//

import SwiftData
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // Belt-and-suspenders: the AppIcon asset drives the Dock icon, but set it
        // explicitly too so a stale/incomplete icon cache can't leave us on the
        // generic grey placeholder.
        if let icon = NSImage(named: "AppIcon") {
            NSApp.applicationIconImage = icon
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        if flag {
            return true
        }
        if let window = NSApp.windows.first(where: { !($0 is NSPanel) && $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
            return false
        }
        // No main window survives (can happen once the WindowGroup's scene is
        // fully torn down) — ask a live SwiftUI view to recreate it via openWindow,
        // since AppKit alone isn't guaranteed to restore the WindowGroup here.
        NotificationCenter.default.post(name: .droneReopenRequested, object: nil)
        return false
    }
}

extension Notification.Name {
    static let droneReopenRequested = Notification.Name("droneReopenRequested")
}

@main
struct droneApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    let container: ModelContainer
    @StateObject private var server: Server
    @StateObject private var player: APlayer
    @StateObject private var router: NavigationRouter = NavigationRouter()
    @StateObject private var playlistCreation = PlaylistCreationCoordinator()

    /// Identifier AppKit uses to persist the main window's frame in UserDefaults.
    private static let mainWindowAutosaveName = "drone.main.window"

    /// Scene id for the Equalizer window.
    static let eqWindowID = "equalizer"

    init() {
        do {
            // Song is registered even though nothing inserts it today: it's a
            // @Model, so leaving it out of the schema is a latent footgun if a
            // future call path persists one. Adding a new, unreferenced entity is
            // an additive (safe) migration.
            let schema = Schema([
                Server.self,
                Artist.self,
                Album.self,
                Song.self,
            ])
            let config = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false
            )
            container = try ModelContainer(
                for: schema,
                configurations: [config]
            )

            let context = container.mainContext
            let fetchRequest = FetchDescriptor<Server>()
            let existingServers = try context.fetch(fetchRequest)

            let srv: Server
            if let firstServer = existingServers.first {
                srv = firstServer
            } else {
                srv = Server()
                context.insert(srv)
            }

            _server = StateObject(wrappedValue: srv)
            _player = StateObject(wrappedValue: APlayer(server: srv))
        } catch {
            fatalError("Could not initialize SwiftData: \(error)")
        }
    }

    /// Gives the main window a sane frame: restores the saved frame if there is
    /// one, otherwise — or if that frame is implausibly small (e.g. a corrupt
    /// autosave) — sizes to 1100×800 and centers, so the window never opens tiny
    /// in a corner. Also enforces a minimum size. Idempotent: only the first
    /// resolve for a given window applies the frame (the rest are cheap no-ops).
    private static func configureMainWindow(_ window: NSWindow) {
        window.backgroundColor = .background
        window.minSize = NSSize(width: 820, height: 560)

        guard window.frameAutosaveName != mainWindowAutosaveName else { return }

        // One-time reset: existing installs accumulated a bad saved frame (opening
        // small and/or shoved to one side). Clear it once and open a centered,
        // properly-sized window; normal persistence resumes afterward. Bump the
        // version suffix if we ever need to force another reset.
        let resetKey = "drone.window.didResetFrame.v3"
        if !UserDefaults.standard.bool(forKey: resetKey) {
            UserDefaults.standard.set(true, forKey: resetKey)
            // Remove AppKit's stored frame BEFORE adopting the autosave name, so
            // setFrameAutosaveName can't immediately restore the stale frame.
            UserDefaults.standard.removeObject(
                forKey: "NSWindow Frame \(mainWindowAutosaveName)"
            )
            window.setFrameAutosaveName(mainWindowAutosaveName)
            window.setContentSize(NSSize(width: 1100, height: 800))
            window.center()
            window.makeKeyAndOrderFront(nil)
            return
        }

        let restored = window.setFrameUsingName(mainWindowAutosaveName)
        window.setFrameAutosaveName(mainWindowAutosaveName)

        if !restored || window.frame.width < 820 || window.frame.height < 560 {
            window.setContentSize(NSSize(width: 1100, height: 800))
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                // `.newPlaylistPrompt()` must be applied BEFORE the
                // environmentObjects so the prompt modifier (which reads
                // `@EnvironmentObject` coordinator + server) sits *below* the
                // injections and can resolve them. Applied after, it wraps the
                // injected subtree instead of being part of it and traps with
                // "No ObservableObject of type PlaylistCreationCoordinator found".
                .newPlaylistPrompt()
                .environmentObject(server)
                .environmentObject(player)
                .environmentObject(router)
                .environmentObject(playlistCreation)
                .modelContainer(container)
                // Resolve the *actual* window hosting ContentView — more reliable
                // than `NSApp.windows.first(where:)`, which could return the
                // menu-bar-extra panel or another scene's window — and give it a
                // sane frame. Fixes the window reopening tiny in a corner from a
                // stale/implausible saved frame.
                .background(WindowAccessor { Self.configureMainWindow($0) })
        }
        .defaultSize(width: 1100, height: 800)
        .commands {
            CommandGroup(after: .appInfo) {
                EqualizerMenuCommand()
            }
        }

        Window("Equalizer", id: Self.eqWindowID) {
            EqualizerView()
                .environmentObject(player)
                .environmentObject(player.equalizer)
                .environmentObject(router)
                .environmentObject(server)
                .modelContainer(container)
        }
        .defaultSize(width: 760, height: 560)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environmentObject(server)
                .modelContainer(container)
                .onAppear {
                    if let window = NSApplication.shared.windows.first {
                        window.backgroundColor = .background
                    }
                }
        }
        .defaultSize(width: 1000, height: 1000)

        MenuBarExtra("Drone", systemImage: "music.note") {
            MenuBarView()
                .environmentObject(server)
                .environmentObject(player)
                .environmentObject(router)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Bridges to AppKit to hand back the exact `NSWindow` hosting a SwiftUI view —
/// more reliable than scanning `NSApp.windows`, which can return the menu-bar
/// extra's panel or another scene's window.
private struct WindowAccessor: NSViewRepresentable {
    let onResolve: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        // The view isn't attached to a window yet at creation; defer a tick so
        // `view.window` is populated, then also catch later via updateNSView.
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window { onResolve(window) }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let window = nsView.window { onResolve(window) }
    }
}

/// Menu command that opens/focuses the Equalizer window. Lives in a View so it
/// can access the `openWindow` environment action.
private struct EqualizerMenuCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Equalizer…") {
            openWindow(id: droneApp.eqWindowID)
        }
        .keyboardShortcut("e", modifiers: [.command, .option])
    }
}
