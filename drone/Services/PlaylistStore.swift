//
//  PlaylistStore.swift
//  drone
//
//  App-wide cache of the user's playlists, kept populated so the "Add to
//  Playlist" menu can list existing playlists *synchronously*.
//
//  Why this exists: macOS builds menu (and context-menu) content when the menu
//  opens and does NOT refresh it when async data arrives afterwards. A menu that
//  loads playlists in its own `.task` therefore shows an empty list on first
//  open — and for a right-click menu that's torn down after each use, it never
//  shows them at all (you only ever see the static "New Playlist…" item). Reading
//  from this already-populated store sidesteps that: the data is present before
//  the menu content is built.
//
//  Refreshed by `ContentView` on launch, when the server connection changes, and
//  whenever `.dronePlaylistsChanged` fires (create / rename / delete).
//

import Foundation
import SwiftUI

@MainActor
final class PlaylistStore: ObservableObject {
    static let shared = PlaylistStore()

    @Published private(set) var playlists: [PlaylistResponse] = []

    private init() {}

    func refresh(server: Server) async {
        guard !server.baseURL.isEmpty else {
            playlists = []
            return
        }
        do {
            playlists = try await server.getPlaylists().playlist
        } catch {
            Server.logger.error(
                "PlaylistStore refresh failed: \(error.localizedDescription)"
            )
        }
    }
}
