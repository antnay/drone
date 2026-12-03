//
//  AlbumContextMenu.swift
//  drone
//
//  Shared album actions + menu UI. Used by both the right-click context menu
//  on album cards (albums grid / recently added) and the ellipsis (•••) menu
//  in the album detail view, so the action logic lives in exactly one place.
//

import SwiftData
import SwiftUI

// MARK: - Shared actions

/// Encapsulates the "what happens when you pick an album menu item" logic so
/// the context menu and the detail-view ellipsis menu share one implementation.
///
/// Value type holding the album plus the dependencies the actions need; views
/// construct it from their environment and pass it to `albumMenuButtons`.
@MainActor
struct AlbumActions {
    let album: Album
    let server: Server
    let player: APlayer
    let router: NavigationRouter
    let modelContext: ModelContext

    // MARK: Playback

    func play() {
        loadSongs { songs in
            guard !songs.isEmpty else { return }
            player.playAlbum(songs: songs, startingAt: 0)
        }
    }

    func shuffle() {
        loadSongs { songs in
            guard !songs.isEmpty else { return }
            player.shuffleAlbum(songs)
        }
    }

    func playNext() {
        loadSongs { songs in
            // addNext inserts right after the current track, so inserting in
            // reverse preserves album order.
            for song in songs.reversed() {
                player.addNext(song: song)
            }
        }
    }

    func addToQueue() {
        loadSongs { songs in
            for song in songs {
                player.addToQueue(song: song)
            }
        }
    }

    // MARK: Favorite / Rating

    /// Toggles the album's favorite state. Optimistic: flips the local @Model
    /// flag immediately, then fires the star/unstar call. On failure we log and
    /// revert so the UI doesn't lie about server state.
    func toggleFavorite() {
        let newValue = !album.starred
        album.starred = newValue
        let albumId = album.albumId
        let server = server
        let album = album
        Task { @MainActor in
            do {
                if newValue {
                    try await server.star(albumId: albumId)
                } else {
                    try await server.unstar(albumId: albumId)
                }
                NotificationCenter.default.post(name: .droneFavoritesChanged, object: nil)
            } catch {
                // Only revert if the user hasn't toggled again since: a rapid
                // double-tap can land a second optimistic flip before this catch
                // runs, and a blind revert would clobber it.
                if album.starred == newValue { album.starred = !newValue }
                Server.logger.error(
                    "Album favorite toggle failed: \(error.localizedDescription)"
                )
            }
        }
    }

    /// Sets a 0–5 rating on the album. Optimistic + fire-and-forget (revert on
    /// failure). Passing the current rating again clears it (rating 0).
    func setRating(_ rating: Int) {
        let previous = album.userRating
        let newValue = rating == previous ? 0 : rating
        album.userRating = newValue
        let albumId = album.albumId
        let server = server
        let album = album
        Task { @MainActor in
            do {
                try await server.setRating(id: albumId, rating: newValue)
                NotificationCenter.default.post(name: .droneFavoritesChanged, object: nil)
            } catch {
                // Only revert if our optimistic value is still the current one;
                // a rapid re-tap may have set a newer value we mustn't stomp.
                if album.userRating == newValue { album.userRating = previous }
                Server.logger.error(
                    "Album rating failed: \(error.localizedDescription)"
                )
            }
        }
    }

    // MARK: Playlists

    /// Adds every song on the album to an existing playlist.
    func addToPlaylist(playlistId: String) {
        loadSongs { songs in
            let ids = songs.map(\.songID)
            guard !ids.isEmpty else { return }
            Task { @MainActor in
                do {
                    try await server.updatePlaylist(
                        playlistId: playlistId, songIdsToAdd: ids
                    )
                } catch {
                    Server.logger.error(
                        "Add album to playlist failed: \(error.localizedDescription)"
                    )
                }
            }
        }
    }

    /// Loads the album's song ids (track-ordered) and hands them to `completion`
    /// on the main actor. Used to seed a new playlist with the album's contents.
    func collectSongIds(_ completion: @escaping ([String]) -> Void) {
        loadSongs { songs in completion(songs.map(\.songID)) }
    }

    // MARK: Navigation

    func navigateToArtist() {
        let id = album.artistId
        guard !id.isEmpty else { return }
        let descriptor = FetchDescriptor<Artist>(
            predicate: #Predicate { $0.artistID == id }
        )
        guard let artist = (try? modelContext.fetch(descriptor))?.first else { return }
        router.navigate(to: artist)
    }

    // MARK: Helpers

    /// Fetches the album's songs (track-ordered) and hands them to `completion`
    /// on the main actor. Failures are logged and yield no action.
    private func loadSongs(_ completion: @escaping ([Song]) -> Void) {
        let albumId = album.albumId
        let server = server
        Task { @MainActor in
            do {
                let response = try await server.getAlbum(albumId: albumId)
                let mapped: [Song] = response.song.map { Song(response: $0) }
                let songs: [Song] = mapped.sorted { lhs, rhs in
                    if lhs.discNumber == rhs.discNumber {
                        return lhs.track < rhs.track
                    }
                    return lhs.discNumber < rhs.discNumber
                }
                completion(songs)
            } catch {
                Server.logger.error(
                    "Album menu: failed to load songs: \(error.localizedDescription)"
                )
            }
        }
    }
}

// MARK: - Shared menu buttons

/// The menu items shown by both the album context menu and the ellipsis menu.
/// Centralised so the two entry points can never drift apart.
@MainActor
@ViewBuilder
func albumMenuButtons(
    _ actions: AlbumActions,
    playlistCreation: PlaylistCreationCoordinator,
    includeGoToArtist: Bool = true
) -> some View {
    Button { actions.play() } label: {
        Label("Play", systemImage: "play.fill")
    }
    Button { actions.shuffle() } label: {
        Label("Shuffle", systemImage: "shuffle")
    }
    Divider()
    Button { actions.playNext() } label: {
        Label("Play Next", systemImage: "arrow.forward.to.line")
    }
    Button { actions.addToQueue() } label: {
        Label("Add to Queue", systemImage: "text.badge.plus")
    }
    Divider()
    Button { actions.toggleFavorite() } label: {
        Label(
            actions.album.starred ? "Remove from Favorites" : "Favorite",
            systemImage: actions.album.starred ? "heart.slash" : "heart"
        )
    }
    RatingMenu(current: actions.album.userRating) { actions.setRating($0) }
    AddToPlaylistMenu(
        onAddToExisting: { actions.addToPlaylist(playlistId: $0) },
        onCreateNew: {
            // Seed the new playlist with the album's songs once the user names
            // it. loadSongs is async, so collect ids then raise the prompt.
            actions.collectSongIds { ids in
                playlistCreation.requestNewPlaylist(songIds: ids)
            }
        }
    )
    if includeGoToArtist {
        Divider()
        Button { actions.navigateToArtist() } label: {
            Label("Go to Artist", systemImage: "music.mic")
        }
    }
}

// MARK: - Right-click context menu modifier

private struct AlbumContextMenuModifier: ViewModifier {
    let album: Album
    @EnvironmentObject var server: Server
    @EnvironmentObject var player: APlayer
    @EnvironmentObject var router: NavigationRouter
    @EnvironmentObject var playlistCreation: PlaylistCreationCoordinator
    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content.contextMenu {
            albumMenuButtons(
                AlbumActions(
                    album: album,
                    server: server,
                    player: player,
                    router: router,
                    modelContext: modelContext
                ),
                playlistCreation: playlistCreation
            )
        }
    }
}

extension View {
    func albumContextMenu(album: Album) -> some View {
        modifier(AlbumContextMenuModifier(album: album))
    }
}
