//
//  SongsView.swift
//  drone
//
//  Created by Anthony on 9/4/25.
//

import SwiftData
import SwiftUI

struct SongsView: View {
    @EnvironmentObject var server: Server
    @EnvironmentObject var player: APlayer
    @EnvironmentObject var router: NavigationRouter
    @Environment(\.modelContext) private var modelContext
    @State private var songs: [Song] = []
    @State private var isLoading = false
    @State private var hasMore = true
    @State private var offset = 0
    @State private var hoveredSongID: String?
    private let pageSize = 100

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                actionBar
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)

                Divider().opacity(0.3)

                columnHeader
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)

                Divider().opacity(0.15)

                if songs.isEmpty && isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(songs.enumerated()), id: \.element.id) {
                            index,
                            song in
                            songRow(song: song, index: index)
                                .onAppear {
                                    if song.id == songs.last?.id {
                                        loadMore()
                                    }
                                }
                        }
                        if isLoading && !songs.isEmpty {
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: 52)
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }
        }
        .clearHoverOnRightClick { hoveredSongID = nil }
        .task { loadMore() }
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button(action: { player.playAlbum(songs: songs, startingAt: 0) }) {
                Label("Play", systemImage: "play.fill")
            }
            .buttonStyle(PillButtonStyle())
            .disabled(songs.isEmpty)

            Button(action: { Task { await player.shuffleLibrary() } }) {
                Group {
                    if player.isShuffling {
                        Label("Shuffling…", systemImage: "shuffle")
                    } else {
                        Label("Shuffle", systemImage: "shuffle")
                    }
                }
            }
            .buttonStyle(PillButtonStyle())
            .disabled(player.isShuffling)

            Spacer()

            if !songs.isEmpty {
                Text("\(songs.count)\(hasMore ? "+" : "") songs")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var columnHeader: some View {
        HStack(spacing: 0) {
            Spacer().frame(width: 20)
            Text("Title")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Artist")
                .frame(width: 180, alignment: .leading)
            Text("Album")
                .frame(width: 200, alignment: .leading)
            Text("Year")
                .frame(width: 52, alignment: .trailing)
            Text("Time")
                .frame(width: 52, alignment: .trailing)
            Spacer().frame(width: 36)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
    }

    private func songRow(song: Song, index: Int) -> some View {
        let isHovered = hoveredSongID == song.songID
        let isCurrent = song.songID == player.current?.songID
        return Button(action: {
            player.playAlbum(songs: songs, startingAt: index)
        }) {
            HStack(spacing: 0) {
                // Now-playing indicator: a waveform animates on the current
                // track (so it's distinguishable from a merely-hovered row),
                // a play glyph previews on hover, otherwise nothing.
                ZStack {
                    if isCurrent {
                        Image(systemName: "waveform")
                            .font(.system(size: 11))
                            .foregroundStyle(.accent)
                            .symbolEffect(
                                .variableColor.iterative,
                                isActive: player.isPlaying
                            )
                    } else if isHovered {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.accent)
                    }
                }
                .frame(width: 20, alignment: .leading)

                Text(song.title)
                    .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(
                        (isCurrent || isHovered) ? Color.accentColor : .primary
                    )
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                linkText(song.artist) { navigateToArtist(song) }
                    .frame(width: 180, alignment: .leading)

                linkText(song.album) { navigateToAlbum(song) }
                    .frame(width: 200, alignment: .leading)

                Text(song.year > 0 ? song.year.description : "—")
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)

                Text(formattedDuration(song.duration))
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)

                SongMenuButton(song: song)
                    .opacity(isHovered ? 1 : 0)
                    .frame(width: 36, alignment: .center)
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            isCurrent
                ? Color.accentColor.opacity(0.08)
                : (isHovered ? Color.primary.opacity(0.05) : .clear)
        )
        .songContextMenu(song: song)
        .onHover { hovering in
            hoveredSongID = hovering ? song.songID : nil
        }
        .overlay(alignment: .bottom) {
            if index < songs.count - 1 {
                Divider().opacity(0.12)
            }
        }
    }

    /// A secondary-text cell (artist/album) that navigates on click. Plain
    /// button with its own contentShape so the tap target is just the text and
    /// doesn't also fire the row's play action. Underlines on hover.
    private func linkText(
        _ title: String,
        action: @escaping () -> Void
    ) -> some View {
        LinkText(title: title, action: action)
    }

    private func navigateToArtist(_ song: Song) {
        let id = song.artistId
        guard !id.isEmpty else { return }
        let d = FetchDescriptor<Artist>(predicate: #Predicate { $0.artistID == id })
        guard let artist = (try? modelContext.fetch(d))?.first else { return }
        router.navigate(to: artist)
    }

    private func navigateToAlbum(_ song: Song) {
        let id = song.albumId
        guard !id.isEmpty else { return }
        let d = FetchDescriptor<Album>(predicate: #Predicate { $0.albumId == id })
        guard let album = (try? modelContext.fetch(d))?.first else { return }
        router.navigate(to: album)
    }

    private func loadMore() {
        guard !isLoading, hasMore else { return }
        isLoading = true
        Task {
            do {
                let results = try await server.search3(
                    songCount: pageSize,
                    songOffset: offset
                )
                let newSongs = results.song.map(Song.init(response:))
                await MainActor.run {
                    songs.append(contentsOf: newSongs)
                    hasMore = newSongs.count == pageSize
                    offset += pageSize
                    isLoading = false
                }
            } catch {
                await MainActor.run {
                    Server.logger.error(
                        "Failed to load songs: \(error.localizedDescription)"
                    )
                    isLoading = false
                }
            }
        }
    }

    private func formattedDuration(_ seconds: Int) -> String {
        "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

/// Clickable secondary-text link (artist / album) used inside a song row.
/// Owns its own hover state so it can underline on hover without affecting the
/// surrounding row. `.contentShape` keeps the tap target to the text alone so
/// it doesn't bubble up to the row's play button.
private struct LinkText: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(isHovered ? Color.primary : .secondary)
                .underline(isHovered)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
