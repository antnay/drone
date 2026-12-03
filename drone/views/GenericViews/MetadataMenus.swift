//
//  MetadataMenus.swift
//  drone
//
//  Shared menu building blocks for favorites, ratings, and "Add to Playlist".
//  Centralised so the song context menu, album context menu, and detail-view
//  ellipsis menus all share one implementation and can't drift apart.
//

import SwiftUI

extension Notification.Name {
    /// Posted after a favorite is toggled or a rating changed (on a song or
    /// album) so open views backed by `getStarred2` (e.g. FavoritesView) reload.
    static let droneFavoritesChanged = Notification.Name("droneFavoritesChanged")
}

// MARK: - Rating submenu

/// A "Rating ▸" submenu offering 0–5 stars. `current` drives the checkmark;
/// picking the current value again clears it (handled by the caller passing 0).
struct RatingMenu: View {
    let current: Int
    let onSelect: (Int) -> Void

    var body: some View {
        Menu {
            Button {
                onSelect(0)
            } label: {
                // Only the current row shows a checkmark; others use a plain
                // Label with no symbol (an empty systemImage makes SF Symbols
                // log "No symbol named ''").
                if current == 0 {
                    Label("None", systemImage: "checkmark")
                } else {
                    Text("None")
                }
            }
            ForEach(1...5, id: \.self) { stars in
                Button {
                    onSelect(stars)
                } label: {
                    // Show the chosen count as filled stars; a checkmark marks
                    // the current rating (others carry no symbol — see above).
                    let title = String(repeating: "★", count: stars)
                    if current == stars {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(title)
                    }
                }
            }
        } label: {
            Label("Rating", systemImage: "star")
        }
    }
}

// MARK: - Interactive star rating control

/// A 5-star rating control. Clicking a star sets that rating; clicking the
/// current rating again clears it (passes 0). Hover previews the prospective
/// rating. Used in the album detail header.
struct StarRatingControl: View {
    let rating: Int
    let onSet: (Int) -> Void
    @State private var hovered: Int = 0

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { star in
                let filled = star <= (hovered > 0 ? hovered : rating)
                Image(systemName: filled ? "star.fill" : "star")
                    .font(.system(size: 13))
                    .foregroundStyle(filled ? Color.accentColor : .secondary)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        // Tapping the current rating clears it.
                        onSet(star == rating ? 0 : star)
                    }
                    .onHover { inside in
                        hovered = inside ? star : 0
                    }
            }
        }
    }
}

// MARK: - Add to Playlist submenu

/// An "Add to Playlist ▸" submenu that lazily loads the playlist list the first
/// time it's opened (so the list is never kept resident), offers each existing
/// playlist, and a "New Playlist…" action. The actual add/create is delegated
/// to the caller via closures so this view stays reusable for songs and albums.
struct AddToPlaylistMenu: View {
    let onAddToExisting: (String) -> Void
    let onCreateNew: () -> Void

    // Reads the preloaded shared cache rather than loading on open: macOS won't
    // refresh an already-open menu with async data, so a per-open `.task` fetch
    // never populates a right-click menu. `PlaylistStore` is kept warm by
    // ContentView, so the list is already present when this menu is built.
    @ObservedObject private var store = PlaylistStore.shared

    var body: some View {
        Menu {
            Button {
                onCreateNew()
            } label: {
                Label("New Playlist…", systemImage: "plus")
            }
            if !store.playlists.isEmpty {
                Divider()
                ForEach(store.playlists) { playlist in
                    Button(playlist.name) {
                        onAddToExisting(playlist.id)
                    }
                }
            }
        } label: {
            Label("Add to Playlist", systemImage: "text.badge.plus")
        }
    }
}
