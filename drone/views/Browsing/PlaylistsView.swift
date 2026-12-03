//
//  PlaylistsView.swift
//  drone
//
//  Grid of the server's playlists. Playlists are network-backed and NOT
//  persisted in SwiftData (per the app's "don't persist network-backed lists"
//  rule) — fetched on demand and held in @State. Tapping a playlist pushes a
//  PlaylistDetailView; the "+" creates a new (empty) playlist.
//

import Foundation
import SwiftUI

struct PlaylistsView: View {
    @EnvironmentObject var server: Server
    @EnvironmentObject var router: NavigationRouter
    @EnvironmentObject var playlistCreation: PlaylistCreationCoordinator

    @State private var playlists: [PlaylistResponse] = []
    @State private var isLoading = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Playlists")
                        .font(.system(size: 28, weight: .bold))
                    Spacer()
                    Button {
                        // Creates an initially-empty playlist via the shared
                        // name prompt.
                        playlistCreation.requestNewPlaylist(songIds: [])
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.plain)
                    .help("New Playlist")
                }
                .padding(.horizontal, design.View.horizontalPadding)
                .padding(.top, 20)

                content
                    .padding(.horizontal, design.View.horizontalPadding)
            }
            .padding(.bottom, 40)
        }
        .task { await load() }
        // Reload after create/delete/update elsewhere in the app.
        .onReceive(NotificationCenter.default.publisher(for: .dronePlaylistsChanged)) { _ in
            Task { await load() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if playlists.isEmpty {
            VStack(spacing: 8) {
                if isLoading {
                    ProgressView()
                } else {
                    Text("No playlists")
                        .foregroundColor(.secondary)
                    Text("Use the + button or add songs from their menu.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 240)
        } else {
            LazyVGrid(columns: columns, spacing: design.Grid.verticalSpacing) {
                ForEach(playlists) { playlist in
                    PlaylistCard(playlist: playlist)
                }
            }
        }
    }

    private var columns: [GridItem] {
        [
            GridItem(
                .adaptive(minimum: design.Grid.width),
                spacing: design.Grid.horizontalSpacing,
                alignment: .topLeading
            )
        ]
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            playlists = try await server.getPlaylists().playlist
        } catch {
            Server.logger.error(
                "Load playlists failed: \(error.localizedDescription)"
            )
        }
    }
}

/// A playlist tile: cover art (if the server provides one) plus name and song
/// count. Tapping navigates to the playlist detail view.
struct PlaylistCard: View {
    let playlist: PlaylistResponse
    @EnvironmentObject var server: Server
    @EnvironmentObject var router: NavigationRouter
    @State private var image: NSImage?

    var body: some View {
        Button {
            router.navigate(
                to: PlaylistDestination(id: playlist.id, name: playlist.name)
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        RoundedRectangle(cornerRadius: design.AlbumCard.cornerRadius)
                            .fill(Color.secondary.opacity(0.1))
                            .overlay(
                                Image(systemName: "music.note.list")
                                    .font(.system(size: 40))
                                    .foregroundStyle(.secondary.opacity(0.3))
                            )
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .cornerRadius(design.AlbumCard.cornerRadius)
                .shadow(color: .black.opacity(0.1), radius: 4, x: 0, y: 2)
                .task {
                    guard let coverArt = playlist.coverArt, !coverArt.isEmpty else { return }
                    // Grid card: request ~2× the card point width in pixels; the
                    // manager checks memory/disk before hitting the network.
                    let scale = NSScreen.main?.backingScaleFactor ?? 2
                    let pixelSize = Int(design.AlbumCard.cardWidth * scale)
                    guard let url = server.coverArtURL(
                        id: coverArt, size: ImageCacheManager.masterSize
                    ) else { return }
                    image = try? await ImageCacheManager.shared.image(
                        for: coverArt,
                        pixelSize: pixelSize
                    ) { try await URLSession.shared.data(from: url).0 }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name)
                        .font(design.AlbumCard.titleFont)
                        .lineLimit(design.AlbumCard.titleLineLimit)
                        .foregroundStyle(.primary)
                    Text("\(playlist.songCount ?? 0) songs")
                        .font(design.AlbumCard.artistFont)
                        .foregroundColor(design.AlbumCard.artistColor)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

private typealias design = Design.Detail
