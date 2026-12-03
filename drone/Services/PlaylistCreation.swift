//
//  PlaylistCreation.swift
//  drone
//
//  Coordinates the "New Playlist…" name prompt. Context menus can't present a
//  sheet/alert directly (the menu tears down before a sheet can attach), so the
//  menu items instead ask this app-wide coordinator to raise a prompt, and a
//  single alert modifier near the window root performs the actual creation with
//  the song ids the caller handed over.
//

import SwiftUI

@MainActor
final class PlaylistCreationCoordinator: ObservableObject {
    /// Non-nil while the prompt is shown; carries the song ids to seed the new
    /// playlist with (empty for an initially-empty playlist).
    @Published var pendingSongIds: [String]? = nil
    @Published var isPresented = false

    func requestNewPlaylist(songIds: [String]) {
        pendingSongIds = songIds
        isPresented = true
    }
}

/// Attach once near the window root. Presents the name alert and creates the
/// playlist via the server, then triggers a refresh notification so open
/// playlist views can reload.
struct NewPlaylistPromptModifier: ViewModifier {
    @EnvironmentObject var coordinator: PlaylistCreationCoordinator
    @EnvironmentObject var server: Server
    @State private var name: String = ""

    func body(content: Content) -> some View {
        content.alert(
            "New Playlist",
            isPresented: $coordinator.isPresented
        ) {
            TextField("Playlist name", text: $name)
            Button("Cancel", role: .cancel) {
                name = ""
                coordinator.pendingSongIds = nil
            }
            Button("Create") {
                create()
            }
        } message: {
            Text("Enter a name for the new playlist.")
        }
    }

    private func create() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let songIds = coordinator.pendingSongIds ?? []
        name = ""
        coordinator.pendingSongIds = nil
        guard !trimmed.isEmpty else { return }
        Task { @MainActor in
            do {
                try await server.createPlaylist(name: trimmed, songIds: songIds)
                NotificationCenter.default.post(name: .dronePlaylistsChanged, object: nil)
            } catch {
                Server.logger.error(
                    "Create playlist failed: \(error.localizedDescription)"
                )
            }
        }
    }
}

extension View {
    func newPlaylistPrompt() -> some View {
        modifier(NewPlaylistPromptModifier())
    }
}

extension Notification.Name {
    /// Posted after a playlist is created/updated/deleted so open views reload.
    static let dronePlaylistsChanged = Notification.Name("dronePlaylistsChanged")
}
