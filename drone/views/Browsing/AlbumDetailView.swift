//
//  AlbumDetailView.swift
//  drone
//
//  Created by Anthony on 5/19/26.
//

import SwiftUI

struct AlbumDetailView: View {
    @EnvironmentObject var server: Server
    @EnvironmentObject var player: APlayer
    @EnvironmentObject var router: NavigationRouter
    @EnvironmentObject var playlistCreation: PlaylistCreationCoordinator
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.modelContext) private var modelContext
    let album: Album
    @State private var songs: [Song] = []
    @State private var isLoading = true
    @State private var image: NSImage?
    @State private var hoveredSongID: String?
    @State private var isArtistHovered = false

    var body: some View {
        // Guard against the narrow race where a background sync deletes this
        // album while the user is viewing it (AlbumDetailView holds the Album as
        // a navigation value, so the model can go `isDeleted` out from under us).
        // Reading a deleted model's persisted properties can trap, so bail to a
        // graceful placeholder rather than rendering header/songList off it.
        if album.isDeleted {
            VStack(spacing: 8) {
                Image(systemName: "questionmark.square.dashed")
                    .font(.system(size: 36))
                    .foregroundStyle(.secondary)
                Text("This album is no longer in your library")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            content
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                    .padding(.bottom, 20)

                Divider().opacity(0.3)

                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    songList
                }
            }
        }
        .clearHoverOnRightClick { hoveredSongID = nil }
        .task {
            await loadAlbum()
        }
    }

    private var albumActions: AlbumActions {
        AlbumActions(
            album: album,
            server: server,
            player: player,
            router: router,
            modelContext: modelContext
        )
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 24) {
            // Cover art
            ZStack {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.secondary.opacity(0.15))
                        .overlay(
                            Image(systemName: "music.note")
                                .font(.system(size: 48))
                                .foregroundStyle(.secondary.opacity(0.3))
                        )
                }
            }
            .frame(width: 280, height: 280)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        Color(nsColor: .gray),
                        //                        LinearGradient(
                        //                            colors: [
                        //                                Color.white.opacity(0.5),
                        //                                Color.white.opacity(0.15),
                        //                                Color.black.opacity(0.1),
                        //                                Color.white.opacity(0.2),
                        //                            ],
                        //                            startPoint: .topLeading,
                        //                            endPoint: .bottomTrailing
                        //                        ),
                        lineWidth: 0.35
                    )
            )
            .shadow(
                color:
                    colorScheme == .dark
                    ? Color.black.opacity(0.2) : Color.black.opacity(0.95),
                radius: 8,
                x: 0,
                y: 4
            )

            // Album info
            VStack(alignment: .leading, spacing: 2) {
                Text(album.name)
                    .font(.system(size: 24, weight: .semibold))
                    .lineLimit(2)

                // Artist name links to the artist's detail. Same accent styling
                // as before; underlines on hover like the Songs-view links.
                Button { albumActions.navigateToArtist() } label: {
                    Text(album.artist)
                        .font(.system(size: 24, weight: .regular))
                        .foregroundStyle(.accent)
                        .underline(isArtistHovered)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isArtistHovered = $0 }

                HStack(spacing: 4) {
                    if !album.genre.isEmpty {
                        // Genre is a link to a locally-filtered albums list.
                        Button {
                            router.navigate(to: GenreDestination(name: album.genre))
                        } label: {
                            Text(album.genre)
                                .foregroundStyle(.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    if album.year > 0 {
                        if !album.genre.isEmpty { Text("·") }
                        Text(album.year.description)
                    }
                    if !songs.isEmpty {
                        Text("·")
                        Text("\(songs.count) songs, \(formattedTotalDuration)")
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

                Spacer().frame(height: 8)

                // Favorite + rating row.
                HStack(spacing: 12) {
                    Button {
                        albumActions.toggleFavorite()
                    } label: {
                        Image(systemName: album.starred ? "heart.fill" : "heart")
                            .font(.system(size: 16))
                            .foregroundStyle(album.starred ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(album.starred ? "Remove from Favorites" : "Favorite")

                    StarRatingControl(rating: album.userRating) { albumActions.setRating($0) }
                }

                Spacer().frame(height: 12)

                HStack(spacing: 12) {
                    Button(action: {
                        player.playAlbum(songs: songs, startingAt: 0)
                    }) {
                        Label("Play", systemImage: "play.fill")
                    }
                    .buttonStyle(PillButtonStyle())
                    Button(action: { player.shuffleAlbum(songs) }) {
                        Label("Shuffle", systemImage: "shuffle")
                    }
                    .buttonStyle(PillButtonStyle())

                    Menu {
                        albumMenuButtons(
                            albumActions,
                            playlistCreation: playlistCreation,
                            includeGoToArtist: false
                        )
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
        }
    }
    // MARK: - Song List

    private var songList: some View {
        VStack(spacing: 0) {
            ForEach(Array(songs.enumerated()), id: \.element.id) {
                index,
                song in
                songRow(song: song, index: index)
            }
        }
        .padding(.horizontal, 24)
    }

    private func songRow(song: Song, index: Int) -> some View {
        let isCurrent = song.songID == player.current?.songID
        return Button(action: { player.playAlbum(songs: songs, startingAt: index) }) {
            HStack(spacing: 16) {
                // Waveform when current, play icon on hover, otherwise track number
                ZStack {
                    if isCurrent {
                        Image(systemName: "waveform")
                            .font(.system(size: 12))
                            .foregroundStyle(.accent)
                            .symbolEffect(
                                .variableColor.iterative,
                                isActive: player.isPlaying
                            )
                    } else if hoveredSongID == song.songID {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.accent)
                    } else {
                        Text("\(song.track)")
                            .font(.system(size: 14).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 30, alignment: .trailing)

                Text(song.title)
                    .font(.system(size: 14, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(
                        (isCurrent || hoveredSongID == song.songID)
                            ? Color.accentColor : .primary
                    )
                    .lineLimit(1)

                Spacer()

                Text(formattedDuration(song.duration))
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(.secondary)

                SongMenuButton(song: song, font: .system(size: 14))
                    .opacity(hoveredSongID == song.songID ? 1 : 0)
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

    private func loadAlbum() async {
        // Load cover art. The header draws it at 280pt; request ~2× in pixels so
        // it stays crisp on Retina while the manager handles cache + downsample.
        if !album.coverArt.isEmpty {
            let id = album.coverArt
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            let pixelSize = Int(280 * scale)
            if let url = server.coverArtURL(id: id, size: ImageCacheManager.masterSize) {
                image = try? await ImageCacheManager.shared.image(
                    for: id,
                    pixelSize: pixelSize
                ) { try await URLSession.shared.data(from: url).0 }
            }
        }
        // Load songs
        do {
            let response = try await server.getAlbum(albumId: album.albumId)
            songs = response.song.map(Song.init(response:)).sorted {
                $0.discNumber == $1.discNumber
                    ? $0.track < $1.track : $0.discNumber < $1.discNumber
            }
            isLoading = false
        } catch {
            Server.logger.error(
                "Failed to load album: \(error.localizedDescription)"
            )
            isLoading = false
        }
    }

    //    private func playAll() {
    //        player.play(songs: songs, startingAt: 0)
    //    }
    //
    //    private func shuffleAll() {
    //        player.play(songs: songs.shuffled(), startingAt: 0)
    //    }
    //
    //    private func playSong(at index: Int) {
    //        player.play(songs: songs, startingAt: index)
    //    }

    private var formattedTotalDuration: String {
        let total = songs.reduce(0) { $0 + $1.duration }
        let minutes = total / 60
        if minutes >= 60 {
            return "\(minutes / 60) hr \(minutes % 60) min"
        }
        return "\(minutes) min"
    }

    private func formattedDuration(_ seconds: Int) -> String {
        "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.vertical, 10)
            .frame(width: 104, height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(.accent)
            )
    }
}
