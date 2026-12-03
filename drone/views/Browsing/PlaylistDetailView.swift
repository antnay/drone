//
//  PlaylistDetailView.swift
//  drone
//
//  Shows a single playlist's songs in a track list (mirroring AlbumDetailView),
//  with Play / Shuffle, rename, delete, and per-song removal. The playlist is
//  fetched on demand (never persisted). Edits call updatePlaylist/deletePlaylist
//  and then re-fetch so the view reflects the server's canonical state.
//

import SwiftUI

struct PlaylistDetailView: View {
    @EnvironmentObject var server: Server
    @EnvironmentObject var player: APlayer
    @EnvironmentObject var router: NavigationRouter
    @Environment(\.dismiss) private var dismiss

    let destination: PlaylistDestination

    @State private var name: String
    @State private var songs: [Song] = []
    @State private var isLoading = true
    @State private var hoveredSongID: String?
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false

    init(destination: PlaylistDestination) {
        self.destination = destination
        _name = State(initialValue: destination.name)
    }

    var body: some View {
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
                } else if songs.isEmpty {
                    Text("This playlist is empty")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    songList
                }
            }
        }
        .clearHoverOnRightClick { hoveredSongID = nil }
        .task { await load() }
        .alert("Rename Playlist", isPresented: $showRenameAlert) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { rename() }
        }
        .confirmationDialog(
            "Delete “\(name)”?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes the playlist on the server.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name)
                .font(.system(size: 28, weight: .bold))
                .lineLimit(2)

            if !songs.isEmpty {
                Text("\(songs.count) songs · \(formattedTotalDuration)")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            Spacer().frame(height: 8)

            HStack(spacing: 12) {
                Button(action: { player.playAlbum(songs: songs, startingAt: 0) }) {
                    Label("Play", systemImage: "play.fill")
                }
                .buttonStyle(PillButtonStyle())
                .disabled(songs.isEmpty)

                Button(action: { player.shuffleAlbum(songs) }) {
                    Label("Shuffle", systemImage: "shuffle")
                }
                .buttonStyle(PillButtonStyle())
                .disabled(songs.isEmpty)

                Menu {
                    Button {
                        renameText = name
                        showRenameAlert = true
                    } label: {
                        Label("Rename…", systemImage: "pencil")
                    }
                    Divider()
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        Label("Delete Playlist", systemImage: "trash")
                    }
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

    private var songList: some View {
        VStack(spacing: 0) {
            ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                songRow(song: song, index: index)
            }
        }
        .padding(.horizontal, 24)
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
                    } else {
                        Text("\(index + 1)")
                            .font(.system(size: 14).monospacedDigit())
                            .foregroundStyle(.secondary)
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

                // Remove-from-playlist appears on hover, alongside the shared
                // song ellipsis menu.
                Button {
                    removeSong(at: index)
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .opacity(isHovered ? 1 : 0)
                .help("Remove from Playlist")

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

    // MARK: - Data

    private func load() async {
        isLoading = true
        do {
            if let playlist = try await server.getPlaylist(id: destination.id) {
                name = playlist.name
                songs = (playlist.entry ?? []).map(Song.init(response:))
            }
        } catch {
            Server.logger.error(
                "Load playlist failed: \(error.localizedDescription)"
            )
        }
        isLoading = false
    }

    private func rename() {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != name else { return }
        let previous = name
        name = trimmed  // optimistic
        let id = destination.id
        Task { @MainActor in
            do {
                try await server.updatePlaylist(playlistId: id, name: trimmed)
                NotificationCenter.default.post(name: .dronePlaylistsChanged, object: nil)
            } catch {
                name = previous
                Server.logger.error(
                    "Rename playlist failed: \(error.localizedDescription)"
                )
            }
        }
    }

    private func removeSong(at index: Int) {
        guard songs.indices.contains(index) else { return }
        songs.remove(at: index)  // optimistic
        let id = destination.id
        Task { @MainActor in
            do {
                try await server.updatePlaylist(
                    playlistId: id, songIndexesToRemove: [index]
                )
            } catch {
                // Reload from the server rather than re-inserting locally: a
                // manual re-insert can land the song at the wrong slot, which
                // then desyncs every later removal's `songIndexToRemove`. The
                // server order is authoritative, so just re-sync to it.
                Server.logger.error(
                    "Remove from playlist failed: \(error.localizedDescription)"
                )
                await load()
            }
        }
    }

    private func delete() {
        let id = destination.id
        Task { @MainActor in
            do {
                try await server.deletePlaylist(id: id)
                NotificationCenter.default.post(name: .dronePlaylistsChanged, object: nil)
                dismiss()
            } catch {
                Server.logger.error(
                    "Delete playlist failed: \(error.localizedDescription)"
                )
            }
        }
    }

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
