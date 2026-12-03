//
//  Albums.swift
//  drone
//
//  Created by Anthony on 9/4/25.
//

import Foundation
import SwiftData
import SwiftUI

/// Client-side album sort options. Drives the `@Query` sort descriptors in
/// `AlbumGridView` — zero network, purely reorders already-synced SwiftData
/// albums. Persisted in UserDefaults via `@AppStorage`.
enum AlbumSort: String, CaseIterable, Identifiable {
    case name = "Name"
    case artist = "Artist"
    case year = "Year"
    case recentlyAdded = "Recently Added"
    case random = "Random"

    var id: String { rawValue }

    /// SortDescriptors for this option. `random` returns an empty descriptor set
    /// and is instead handled by shuffling after fetch (see AlbumGridView).
    var descriptors: [SortDescriptor<Album>] {
        switch self {
        case .name: return [SortDescriptor(\.sortName), SortDescriptor(\.name)]
        case .artist: return [SortDescriptor(\.artist), SortDescriptor(\.year)]
        case .year: return [SortDescriptor(\.year), SortDescriptor(\.sortName)]
        case .recentlyAdded: return [SortDescriptor(\.created, order: .reverse)]
        case .random: return []
        }
    }
}

struct AlbumsView: View {
    // Persisted across launches; the raw value is the enum's rawValue string.
    @AppStorage("albums.sort") private var sortRaw: String = AlbumSort.name.rawValue

    private var sort: AlbumSort {
        AlbumSort(rawValue: sortRaw) ?? .name
    }

    var body: some View {
        AlbumGridView(
            title: "Albums",
            sort: sort,
            sortSelection: Binding(
                get: { self.sort },
                set: { self.sortRaw = $0.rawValue }
            )
        )
    }
}
