import SwiftData
import SwiftUI

// MARK: - Shared song actions

/// Favorite + rating actions for a song. Optimistic: flips the local @Model
/// value immediately, fires the API, reverts on failure. Kept here so the
/// ellipsis button and the right-click menu share one implementation.
@MainActor
enum SongMetadataActions {
    static func toggleFavorite(_ song: Song, server: Server) {
        let newValue = !song.starred
        song.starred = newValue
        let id = song.songID
        Task { @MainActor in
            do {
                if newValue { try await server.star(id: id) }
                else { try await server.unstar(id: id) }
                NotificationCenter.default.post(name: .droneFavoritesChanged, object: nil)
            } catch {
                // Only revert if the user hasn't toggled again since: a rapid
                // double-tap can land a second optimistic flip before this
                // catch runs, and a blind revert would clobber it.
                if song.starred == newValue { song.starred = !newValue }
                Server.logger.error(
                    "Song favorite toggle failed: \(error.localizedDescription)"
                )
            }
        }
    }

    static func setRating(_ song: Song, rating: Int, server: Server) {
        let previous = song.userRating
        // Re-selecting the current rating clears it (0), matching the album path.
        let newValue = rating == previous ? 0 : rating
        song.userRating = newValue
        let id = song.songID
        Task { @MainActor in
            do {
                try await server.setRating(id: id, rating: newValue)
                NotificationCenter.default.post(name: .droneFavoritesChanged, object: nil)
            } catch {
                // Only revert if our optimistic value is still the current one;
                // a rapid re-tap may have set a newer value we mustn't stomp.
                if song.userRating == newValue { song.userRating = previous }
                Server.logger.error(
                    "Song rating failed: \(error.localizedDescription)"
                )
            }
        }
    }

    static func addToPlaylist(_ song: Song, playlistId: String, server: Server) {
        let id = song.songID
        Task { @MainActor in
            do {
                try await server.updatePlaylist(
                    playlistId: playlistId, songIdsToAdd: [id]
                )
            } catch {
                Server.logger.error(
                    "Add song to playlist failed: \(error.localizedDescription)"
                )
            }
        }
    }
}

// MARK: - Shared menu items

/// The favorite / rating / add-to-playlist items shared by both song menus.
@MainActor
@ViewBuilder
func songMetadataMenuItems(
    song: Song,
    server: Server,
    playlistCreation: PlaylistCreationCoordinator
) -> some View {
    Button { SongMetadataActions.toggleFavorite(song, server: server) } label: {
        Label(
            song.starred ? "Remove from Favorites" : "Favorite",
            systemImage: song.starred ? "heart.slash" : "heart"
        )
    }
    RatingMenu(current: song.userRating) {
        SongMetadataActions.setRating(song, rating: $0, server: server)
    }
    AddToPlaylistMenu(
        onAddToExisting: {
            SongMetadataActions.addToPlaylist(song, playlistId: $0, server: server)
        },
        onCreateNew: {
            playlistCreation.requestNewPlaylist(songIds: [song.songID])
        }
    )
}

// MARK: - Ellipsis menu button

struct SongMenuButton: View {
    let song: Song
    var font: Font = .system(size: 12)
    @EnvironmentObject var server: Server
    @EnvironmentObject var player: APlayer
    @EnvironmentObject var router: NavigationRouter
    @EnvironmentObject var playlistCreation: PlaylistCreationCoordinator
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        Menu {
            menuContent
        } label: {
            Image(systemName: "ellipsis")
                .font(font)
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    @ViewBuilder
    private var menuContent: some View {
        Button { player.addNext(song: song) } label: {
            Label("Play Next", systemImage: "arrow.forward.to.line")
        }
        Button { player.addToQueue(song: song) } label: {
            Label("Add to Queue", systemImage: "text.badge.plus")
        }
        Divider()
        songMetadataMenuItems(
            song: song, server: server, playlistCreation: playlistCreation
        )
        Divider()
        Button { navigateToAlbum() } label: {
            Label("Go to Album", systemImage: "square.stack")
        }
        Button { navigateToArtist() } label: {
            Label("Go to Artist", systemImage: "music.mic")
        }
    }

    private func navigateToAlbum() {
        let id = song.albumId
        guard !id.isEmpty else { return }
        let d = FetchDescriptor<Album>(predicate: #Predicate { $0.albumId == id })
        guard let album = (try? modelContext.fetch(d))?.first else { return }
        router.navigate(to: album)
    }

    private func navigateToArtist() {
        let id = song.artistId
        guard !id.isEmpty else { return }
        let d = FetchDescriptor<Artist>(predicate: #Predicate { $0.artistID == id })
        guard let artist = (try? modelContext.fetch(d))?.first else { return }
        router.navigate(to: artist)
    }
}

// MARK: - Right-click context menu modifier

private struct SongContextMenuModifier: ViewModifier {
    let song: Song
    @EnvironmentObject var server: Server
    @EnvironmentObject var player: APlayer
    @EnvironmentObject var router: NavigationRouter
    @EnvironmentObject var playlistCreation: PlaylistCreationCoordinator
    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content.contextMenu {
            Button { player.addNext(song: song) } label: {
                Label("Play Next", systemImage: "arrow.forward.to.line")
            }
            Button { player.addToQueue(song: song) } label: {
                Label("Add to Queue", systemImage: "text.badge.plus")
            }
            Divider()
            songMetadataMenuItems(
                song: song, server: server, playlistCreation: playlistCreation
            )
            Divider()
            Button { navigateToAlbum() } label: {
                Label("Go to Album", systemImage: "square.stack")
            }
            Button { navigateToArtist() } label: {
                Label("Go to Artist", systemImage: "music.mic")
            }
        }
    }

    private func navigateToAlbum() {
        let id = song.albumId
        guard !id.isEmpty else { return }
        let d = FetchDescriptor<Album>(predicate: #Predicate { $0.albumId == id })
        guard let album = (try? modelContext.fetch(d))?.first else { return }
        router.navigate(to: album)
    }

    private func navigateToArtist() {
        let id = song.artistId
        guard !id.isEmpty else { return }
        let d = FetchDescriptor<Artist>(predicate: #Predicate { $0.artistID == id })
        guard let artist = (try? modelContext.fetch(d))?.first else { return }
        router.navigate(to: artist)
    }
}

extension View {
    func songContextMenu(song: Song) -> some View {
        modifier(SongContextMenuModifier(song: song))
    }

    /// Clears hover state on rightMouseDown, before the context menu appears.
    /// Needed because macOS suspends NSTrackingArea events while a context menu
    /// is open, so onHover(false) never fires for the previously hovered row.
    func clearHoverOnRightClick(_ action: @escaping () -> Void) -> some View {
        modifier(ClearHoverOnRightClickModifier(action: action))
    }
}

private struct ClearHoverOnRightClickModifier: ViewModifier {
    let action: () -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { event in
                    action()
                    return event
                }
            }
            .onDisappear {
                if let m = monitor { NSEvent.removeMonitor(m) }
                monitor = nil
            }
    }
}
