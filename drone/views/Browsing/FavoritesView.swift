//
//  FavoritesView.swift
//  drone
//
//  Starred albums and songs, backed by getStarred2. Favorited albums are shown
//  as a grid; favorited songs as a track list. Starred data is network-backed
//  and fetched on demand (not persisted). Starred albums are matched back to
//  local SwiftData Album rows so tapping navigates into the normal album detail.
//
//  Each favorite carries a `HeartBreakButton`: clicking it unstars the item with
//  a little "heart splits in two and falls away" animation, then removes the row.
//

import Foundation
import SwiftData
import SwiftUI

struct FavoritesView: View {
    @EnvironmentObject var server: Server
    @EnvironmentObject var player: APlayer
    @EnvironmentObject var router: NavigationRouter
    @Environment(\.modelContext) private var modelContext

    @State private var albums: [Album] = []
    @State private var songs: [Song] = []
    @State private var isLoading = true
    @State private var hoveredSongID: String?
    @State private var hoveredAlbumID: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Favorites")
                    .font(.system(size: 28, weight: .bold))
                    .padding(.horizontal, design.View.horizontalPadding)
                    .padding(.top, 20)

                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else if albums.isEmpty && songs.isEmpty {
                    Text("No favorites yet")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    if !albums.isEmpty {
                        albumSection
                    }
                    if !songs.isEmpty {
                        songSection
                    }
                }
            }
            .padding(.bottom, 40)
        }
        .clearHoverOnRightClick { hoveredSongID = nil }
        .task { await load() }
        // Reload when a favorite/rating changes anywhere in the app (unstar /
        // unrate from a context menu, etc.) so this view never shows stale rows.
        .onReceive(
            NotificationCenter.default.publisher(for: .droneFavoritesChanged)
        ) { _ in
            Task { await load(showSpinner: false) }
        }
    }

    private var albumSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Albums")
                .font(.system(size: 18, weight: .semibold))
                .padding(.horizontal, design.View.horizontalPadding)

            LazyVGrid(
                columns: [
                    GridItem(
                        .adaptive(minimum: design.Grid.width),
                        spacing: design.Grid.horizontalSpacing,
                        alignment: .topLeading
                    )
                ],
                spacing: design.Grid.verticalSpacing
            ) {
                ForEach(albums) { album in
                    AlbumCard(album: album)
                        // Unlike control, revealed on hover so it doesn't clutter
                        // the grid. Dark disc keeps the heart legible over art.
                        .overlay(alignment: .topTrailing) {
                            HeartBreakButton(size: 15) { unfavoriteAlbum(album) }
                                .padding(7)
                                .background(.black.opacity(0.35), in: Circle())
                                .padding(8)
                                .opacity(hoveredAlbumID == album.id ? 1 : 0)
                                .animation(.easeInOut(duration: 0.15), value: hoveredAlbumID)
                        }
                        .onHover { hoveredAlbumID = $0 ? album.id : nil }
                }
            }
            .padding(.horizontal, design.View.horizontalPadding)
        }
    }

    private var songSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Songs")
                .font(.system(size: 18, weight: .semibold))
                .padding(.horizontal, design.View.horizontalPadding)

            VStack(spacing: 0) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    songRow(song: song, index: index)
                }
            }
            .padding(.horizontal, design.View.horizontalPadding)
        }
    }

    private func songRow(song: Song, index: Int) -> some View {
        let isCurrent = song.songID == player.current?.songID
        let isHovered = hoveredSongID == song.songID
        return Button(action: { player.playAlbum(songs: songs, startingAt: index) }) {
            HStack(spacing: 16) {
                ZStack {
                    if isCurrent {
                        Image(systemName: "waveform")
                            .font(.system(size: 12))
                            .foregroundStyle(.accent)
                            .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                    } else if isHovered {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.accent)
                    }
                }
                .frame(width: 30, alignment: .trailing)

                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title)
                        .font(.system(size: 14, weight: isCurrent ? .semibold : .regular))
                        .foregroundStyle(
                            (isCurrent || isHovered) ? Color.accentColor : .primary
                        )
                        .lineLimit(1)
                    Text(song.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Text(formattedDuration(song.duration))
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(.secondary)

                // Always visible: every row here is a favorite, so the heart is
                // the one-click "unlike" affordance.
                HeartBreakButton(size: 13) { unfavoriteSong(song) }

                SongMenuButton(song: song, font: .system(size: 14))
                    .opacity(isHovered ? 1 : 0)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .songContextMenu(song: song)
        .onHover { hovering in
            hoveredSongID = hovering ? song.songID : nil
        }
        .overlay(alignment: .bottom) {
            if index < songs.count - 1 {
                Divider().opacity(0.2).padding(.leading, 46)
            }
        }
    }

    // MARK: - Unfavorite

    /// Optimistically drops the song from the list (the heart has already played
    /// its break animation), then unstars on the server. On failure we reload the
    /// authoritative list so the song reappears; on success we broadcast so other
    /// views refresh.
    private func unfavoriteSong(_ song: Song) {
        let id = song.songID
        withAnimation(.easeInOut(duration: 0.25)) {
            songs.removeAll { $0.id == song.id }
        }
        Task {
            do {
                try await server.unstar(id: id)
                NotificationCenter.default.post(name: .droneFavoritesChanged, object: nil)
            } catch {
                Server.logger.error("Unstar song failed: \(error.localizedDescription)")
                await load(showSpinner: false)
            }
        }
    }

    private func unfavoriteAlbum(_ album: Album) {
        let albumId = album.albumId
        // Flip the persisted model so the main grid / detail views reflect it too.
        album.starred = false
        withAnimation(.easeInOut(duration: 0.25)) {
            albums.removeAll { $0.id == album.id }
        }
        Task {
            do {
                try await server.unstar(albumId: albumId)
                NotificationCenter.default.post(name: .droneFavoritesChanged, object: nil)
            } catch {
                Server.logger.error("Unstar album failed: \(error.localizedDescription)")
                await load(showSpinner: false)
            }
        }
    }

    /// Loads starred albums/songs. `showSpinner` is false for background
    /// refreshes (a favorites-changed notification) so the list doesn't flash
    /// the ProgressView over already-visible content.
    private func load(showSpinner: Bool = true) async {
        if showSpinner { isLoading = true }
        defer { isLoading = false }
        do {
            let starred = try await server.getStarred2()
            // Match starred albums back to local SwiftData rows so AlbumCard /
            // navigation behave exactly like the main albums grid. Any that
            // aren't locally synced are simply skipped.
            let starredAlbumIds = Set(starred.album.map(\.id))
            let descriptor = FetchDescriptor<Album>()
            let local = (try? modelContext.fetch(descriptor)) ?? []
            albums = local.filter { starredAlbumIds.contains($0.albumId) }
            songs = starred.song.map(Song.init(response:))
        } catch {
            Server.logger.error(
                "Load favorites failed: \(error.localizedDescription)"
            )
        }
    }

    private func formattedDuration(_ seconds: Int) -> String {
        "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

/// A filled heart that, when clicked, splits down the middle into two halves that
/// rotate apart, fall, and fade — a little "unlike" break animation (the same
/// spirit as the now-playing waveform, but for removing a favorite). `onBreak`
/// fires once the animation has essentially played, so the caller can do the
/// actual unstar + row removal.
private struct HeartBreakButton: View {
    var size: CGFloat = 14
    var color: Color = .accentColor
    let onBreak: () -> Void

    @State private var broken = false

    var body: some View {
        Button {
            guard !broken else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.5)) {
                broken = true
            }
            // Let the split play, then hand control back to remove the row.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) {
                onBreak()
            }
        } label: {
            ZStack {
                half(leading: true)
                half(leading: false)
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Remove from Favorites")
    }

    /// One vertical half of the heart (masked), offset/rotated outward when broken.
    private func half(leading: Bool) -> some View {
        Image(systemName: "heart.fill")
            .font(.system(size: size))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .mask(alignment: leading ? .leading : .trailing) {
                Rectangle().frame(width: size / 2)
            }
            .offset(
                x: broken ? (leading ? -size * 0.55 : size * 0.55) : 0,
                y: broken ? size * 0.5 : 0
            )
            .rotationEffect(
                .degrees(broken ? (leading ? -26 : 26) : 0),
                anchor: .bottom
            )
            .opacity(broken ? 0 : 1)
    }
}

private typealias design = Design.Detail
