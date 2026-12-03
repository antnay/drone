//
//  Albums.swift
//  drone
//
//  Created by Anthony on 9/4/25.
//

import Foundation
import SwiftData
import SwiftUI

struct AlbumGridView: View {
    @EnvironmentObject var server: Server
    @Environment(\.modelContext) private var modelContext
    @Query private var albums: [Album]

    let title: String
    /// Optional sort picker shown in the header. When nil, no picker is drawn
    /// (used by Recently Added / Genre lists that have a fixed order).
    private let sortSelection: Binding<AlbumSort>?
    /// True when the active sort is Random — the fetch order is arbitrary and we
    /// shuffle the results once per appearance for a stable-within-view order.
    private let isRandom: Bool
    @State private var shuffleSeed = UUID()

    init(
        title: String,
        sort: [SortDescriptor<Album>],
        predicate: Predicate<Album>? = nil,
        limit: Int? = nil
    ) {
        self.title = title
        self.sortSelection = nil
        self.isRandom = false
        var descriptor = FetchDescriptor<Album>(
            predicate: predicate,
            sortBy: sort
        )
        descriptor.fetchLimit = limit
        _albums = Query(descriptor)
    }

    /// Sort-picker-driven init. Random is a special case: SwiftData can't order
    /// randomly, so we fetch by name and shuffle the array in `displayedAlbums`.
    init(
        title: String,
        sort: AlbumSort,
        sortSelection: Binding<AlbumSort>,
        predicate: Predicate<Album>? = nil
    ) {
        self.title = title
        self.sortSelection = sortSelection
        self.isRandom = sort == .random
        let descriptors = sort.descriptors.isEmpty
            ? [SortDescriptor(\Album.sortName)]
            : sort.descriptors
        _albums = Query(
            FetchDescriptor<Album>(predicate: predicate, sortBy: descriptors)
        )
    }

    /// Albums in display order — shuffled (deterministically within a view
    /// lifetime) when the Random sort is active, otherwise the query order.
    private var displayedAlbums: [Album] {
        guard isRandom else { return albums }
        var generator = SeededGenerator(seed: shuffleSeed.hashValue)
        return albums.shuffled(using: &generator)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text(title)
                        .font(.system(size: 28, weight: .bold))
                    Spacer()
                    if let sortSelection {
                        Picker("Sort", selection: sortSelection) {
                            ForEach(AlbumSort.allCases) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                        .pickerStyle(.menu)
                        .fixedSize()
                        .labelsHidden()
                        // Re-roll the random order each time Random is re-picked.
                        .onChange(of: sortSelection.wrappedValue) { _, newValue in
                            if newValue == .random { shuffleSeed = UUID() }
                        }
                    }
                    Button(action: {
                        // Manual refresh → force past the scan gate.
                        Task { await server.sync(modelContext: modelContext, force: true) }
                    }) {
                        if server.getIsloading() {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, design.View.horizontalPadding)
                .padding(.top, 20)

                LazyVGrid(
                    columns: columns,
                    spacing: design.Grid.verticalSpacing
                ) {
                    albumViewBuilder()
                }
                .padding(.horizontal, design.View.horizontalPadding)
            }
            .padding(.bottom, 40)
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

    @ViewBuilder
    private func albumViewBuilder() -> some View {
        if displayedAlbums.isEmpty {
            VStack {
                Spacer()
                Text("No albums available")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity)
                if server.getIsloading() {
                    Text("Syncing library...")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            .frame(height: 300)
        } else {
            ForEach(displayedAlbums) { album in
                AlbumCard(
                    album: album
                )
            }
        }
    }
}

/// Tiny seedable RNG so Random album order is stable within a single view
/// lifetime (otherwise every SwiftUI re-render would reshuffle and the grid
/// would flicker). Re-seeded when the user re-picks Random.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: Int) { state = UInt64(bitPattern: Int64(seed)) &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        // splitmix64
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct AlbumCard: View {
    let album: Album
    var onTap: (() -> Void)? = nil
    @EnvironmentObject var server: Server
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let onTap {
                Button(action: onTap) { cardContent }
            } else {
                NavigationLink(value: album) { cardContent }
            }
        }
        .buttonStyle(.plain)
        .albumContextMenu(album: album)
    }

    private var cardContent: some View {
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
                            Image(systemName: "music.note")
                                .font(.system(size: 40))
                                .foregroundStyle(.secondary.opacity(0.3))
                        )
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .cornerRadius(design.AlbumCard.cornerRadius)
            .shadow(color: .black.opacity(0.1), radius: 4, x: 0, y: 2)
            .task {
                guard !album.coverArt.isEmpty else { return }
                let id = album.coverArt
                // Request art sized to the card (~2× the point width × backing
                // scale) rather than a hardcoded 300. The cache manager owns the
                // fetch so it can check memory/disk before hitting the network.
                let scale = NSScreen.main?.backingScaleFactor ?? 2
                let pixelSize = Int(design.AlbumCard.cardWidth * scale)
                // Fetch the capped master (~600px); the cache downsamples it to
                // `pixelSize` in memory and reuses it for every other size.
                guard let url = server.coverArtURL(
                    id: id, size: ImageCacheManager.masterSize
                ) else { return }
                image = try? await ImageCacheManager.shared.image(
                    for: id,
                    pixelSize: pixelSize
                ) { try await URLSession.shared.data(from: url).0 }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(album.name)
                    .font(design.AlbumCard.titleFont)
                    .lineLimit(design.AlbumCard.titleLineLimit)
                    .foregroundStyle(.primary)
                Text(album.artist)
                    .font(design.AlbumCard.artistFont)
                    .foregroundColor(design.AlbumCard.artistColor)
                    .lineLimit(design.AlbumCard.artistLineLimit)
            }
        }
    }
}

private typealias design = Design.Detail
