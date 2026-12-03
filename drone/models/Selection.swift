//
//  SidebarSelection.swift
//  drone
//
//  Created by Anthony on 9/4/25.
//

import Foundation

enum NavigationItem: String, CaseIterable, Identifiable {
    case recentlyAdded = "Recently Added"
    case artists = "Artists"
    case albums = "Albums"
    case songs = "Songs"
    case playlists = "Playlists"
    case favorites = "Favorites"
    // Genres is intentionally NOT a sidebar tab — it's reached by tapping an
    // album's genre, which pushes a GenreAlbumsView. (Case left out on purpose.)

    var id: String { self.rawValue }

    var icon: String {
        switch self {
        case .recentlyAdded: return "clock"
        case .artists: return "music.mic"
        case .albums: return "square.stack"
        case .songs: return "music.note"
        case .playlists: return "music.note.list"
        case .favorites: return "heart"
        }
    }

    var allowsList: Bool {
        self != .albums
    }

    var displayImageName: String {
        switch self {
        case .recentlyAdded: return "clock"
        case .artists: return "music.mic"
        case .albums: return "square.stack"
        case .songs: return "music.note"
        case .playlists: return "music.note.list"
        case .favorites: return "heart"
        }
    }

    var displayName: String {
        switch self {
        case .recentlyAdded: return "Recently Added"
        case .artists: return "Artists"
        case .albums: return "Albums"
        case .songs: return "Songs"
        case .playlists: return "Playlists"
        case .favorites: return "Favorites"
        }
    }
}

/// Push destination for a playlist's detail view. Lightweight (id + name) so it
/// stays Hashable and cheap to carry on the NavigationPath; the detail view
/// fetches the full playlist (with songs) on demand.
struct PlaylistDestination: Hashable {
    let id: String
    let name: String
}

/// Push destination for a genre's album list. Albums are filtered locally
/// against SwiftData by this name — no network call.
struct GenreDestination: Hashable {
    let name: String
}
