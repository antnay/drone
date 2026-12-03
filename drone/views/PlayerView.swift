import SwiftData
import SwiftUI

struct PlayerView: View {
    @EnvironmentObject var server: Server
    @EnvironmentObject var player: APlayer
    @EnvironmentObject var router: NavigationRouter
    @Environment(\.modelContext) private var modelContext
    @State private var image: NSImage?

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 0) {
                trackInfo
                    .frame(maxWidth: .infinity, alignment: .leading)

                centerColumn
                    .frame(maxWidth: .infinity)

                rightControls
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(.regularMaterial)
        }
        .task(id: player.current?.songID) {
            image = nil
            guard let id = player.current?.coverArt, !id.isEmpty else { return }
            // Small transport thumbnail; the manager checks cache before fetch.
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            let pixelSize = Int(80 * scale)
            guard let url = server.coverArtURL(id: id, size: ImageCacheManager.masterSize) else { return }
            image = try? await ImageCacheManager.shared.image(
                for: id,
                pixelSize: pixelSize
            ) { try await URLSession.shared.data(from: url).0 }
        }
    }

    // MARK: - Left: art + track info

    private var trackInfo: some View {
        HStack(spacing: 12) {
            Button(action: { navigateToAlbum() }) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.secondary.opacity(0.08))
                    if let image, player.current != nil {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
                .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(player.current == nil)

            VStack(alignment: .leading, spacing: 2) {
                Button(action: { navigateToAlbum() }) {
                    Text(player.current?.title ?? " ")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)

                Button(action: { navigateToArtist() }) {
                    Text(player.current?.artist ?? " ")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .buttonStyle(.plain)

                Button(action: { navigateToAlbum() }) {
                    Text(player.current?.album ?? " ")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .buttonStyle(.plain)
            }
            .frame(width: 220, alignment: .leading)
            .opacity(player.current != nil ? 1 : 0)
        }
    }

    private func navigateToAlbum() {
        guard let albumId = player.current?.albumId, !albumId.isEmpty else { return }
        let descriptor = FetchDescriptor<Album>(
            predicate: #Predicate { $0.albumId == albumId }
        )
        guard let album = (try? modelContext.fetch(descriptor))?.first else { return }
        router.navigate(to: album)
    }

    private func navigateToArtist() {
        guard let artistId = player.current?.artistId, !artistId.isEmpty else { return }
        let descriptor = FetchDescriptor<Artist>(
            predicate: #Predicate { $0.artistID == artistId }
        )
        guard let artist = (try? modelContext.fetch(descriptor))?.first else { return }
        router.navigate(to: artist)
    }

    // MARK: - Center: controls + scrubber

    private var centerColumn: some View {
        VStack(spacing: 6) {
            HStack(spacing: 28) {
                Button(action: { player.back() }) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 16))
                }
                .buttonStyle(.plain)

                Button(action: {
                    player.isPlaying ? player.pause() : player.resume()
                }) {
                    Image(
                        systemName: player.isPlaying ? "pause.fill" : "play.fill"
                    )
                    .font(.system(size: 22))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.space, modifiers: [])

                Button(action: { player.forward() }) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 16))
                }
                .buttonStyle(.plain)
            }

            // Leaf subview that observes `player.clock` directly. This is the
            // ONLY view invalidated by the 4 Hz time tick — PlayerView and its
            // environment-object siblings (ContentView, etc.) are not.
            PlaybackProgressBar(
                clock: player.clock,
                duration: player.currentDuration,
                hasTrack: player.current != nil,
                onSeek: { player.seek(to: $0) }
            )
        }
        .frame(maxWidth: 480)
    }

    // MARK: - Right: volume

    private var rightControls: some View {
        HStack(spacing: 8) {
            Image(systemName: volumeIcon)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 16)

            Slider(value: Binding(
                get: { Double(player.volume) },
                set: { player.volume = Float($0) }
            ), in: 0...1)
            .frame(width: 88)
            .controlSize(.small)

            // A bit more breathing room between the volume control and the
            // queue toggle so they don't read as one cluster.
            Spacer().frame(width: 10)

            Button(action: {
                withAnimation(.easeInOut(duration: 0.18)) {
                    player.showQueueSidebar.toggle()
                }
            }) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 14))
                    .foregroundStyle(player.showQueueSidebar ? Color.accentColor : .primary)
            }
            .buttonStyle(.plain)
            .help("Playing Next")
        }
    }

    // MARK: - Helpers

    private var volumeIcon: String {
        switch player.volume {
        case 0: return "speaker.slash.fill"
        case ..<0.33: return "speaker.wave.1.fill"
        case ..<0.66: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }
}

/// Leaf view that owns all time-dependent progress UI (elapsed/remaining labels
/// and the scrubber). It `@ObservedObject`s the `PlaybackClock` so the 4 Hz
/// `currentTime` tick only re-evaluates THIS view — not `PlayerView` or any
/// `@EnvironmentObject var player` holder. Scrubbing state lives here too, since
/// it's only meaningful while this view is on screen.
private struct PlaybackProgressBar: View {
    @ObservedObject var clock: PlaybackClock
    let duration: Double
    let hasTrack: Bool
    let onSeek: (Double) -> Void

    @State private var scrubValue: Double = 0
    @State private var isScrubbing = false

    var body: some View {
        HStack(spacing: 6) {
            Text(formatTime(isScrubbing ? scrubValue : clock.currentTime))
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)

            Slider(
                value: $scrubValue,
                in: 0...max(1, duration)
            ) { editing in
                isScrubbing = editing
                if !editing {
                    onSeek(scrubValue)
                }
            }
            .controlSize(.small)
            .disabled(!hasTrack)

            Text(formatTime(duration))
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .leading)
        }
        // Keep the slider in sync with the clock while not actively dragging.
        // A track change sets `clock.currentTime = 0` (see APlayer.play()), so
        // this same handler also resets the slider to 0 on a new track — no
        // separate `player.current` observation needed.
        .onChange(of: clock.currentTime) { _, newTime in
            if !isScrubbing { scrubValue = newTime }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(seconds)
        let m = s / 60
        if m >= 60 {
            return "\(m / 60):\(String(format: "%02d", m % 60)):\(String(format: "%02d", s % 60))"
        }
        return "\(m):\(String(format: "%02d", s % 60))"
    }
}
