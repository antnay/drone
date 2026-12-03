//
//  GenreAlbumsView.swift
//  drone
//
//  Lists every locally-synced album whose `genre` matches, filtered entirely
//  against SwiftData (no network). Reached by tapping an album's genre link in
//  AlbumDetailView — not a sidebar tab.
//

import Foundation
import SwiftData
import SwiftUI

struct GenreAlbumsView: View {
    let genre: String

    var body: some View {
        // #Predicate captures `genre` by value; exact string match on the
        // persisted Album.genre field.
        AlbumGridView(
            title: genre,
            sort: [SortDescriptor(\.sortName), SortDescriptor(\.name)],
            predicate: #Predicate<Album> { $0.genre == genre }
        )
    }
}
