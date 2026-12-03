//
//  LibrarySettings.swift
//  drone
//
//  Client-side "enable/disable libraries" support. Subsonic/Navidrome has NO
//  API to enable or disable a music folder (library) server-side — the only
//  lever it exposes is the optional `musicFolderId` parameter on browse/list
//  endpoints (getAlbumList, getArtists, search3, getStarred2, …). So we model
//  library enablement entirely on the client: the user's chosen set of enabled
//  folder ids is persisted here, and `Server.sync` loops over just those ids.
//
//  Semantics: an EMPTY stored set means "no explicit choice yet" → include
//  everything (the default, and what the app did before this feature existed).
//  Once the user toggles folders, the explicit set is honored.
//

import Combine
import Foundation

@MainActor
final class LibrarySettingsStore: ObservableObject {
    static let defaultsKey = "library.enabledFolderIds"

    /// The explicitly-enabled folder ids. Empty = "all enabled" (see file note).
    @Published var enabledFolderIds: Set<Int> {
        didSet { persist() }
    }

    /// True when the user has made an explicit choice (non-empty set). When
    /// false, every folder is treated as enabled.
    var hasExplicitSelection: Bool { !enabledFolderIds.isEmpty }

    init() {
        self.enabledFolderIds = LibrarySettingsStore.load()
    }

    func isEnabled(_ folderId: Int) -> Bool {
        enabledFolderIds.isEmpty || enabledFolderIds.contains(folderId)
    }

    func setEnabled(_ enabled: Bool, folderId: Int, knownFolderIds: [Int]) {
        // When going from "all enabled" (empty set) to a partial selection, seed
        // the set with every known folder first so unchecking one leaves the
        // rest enabled rather than disabling everything.
        if enabledFolderIds.isEmpty {
            enabledFolderIds = Set(knownFolderIds)
        }
        if enabled {
            enabledFolderIds.insert(folderId)
        } else {
            enabledFolderIds.remove(folderId)
        }
    }

    private func persist() {
        UserDefaults.standard.set(
            Array(enabledFolderIds), forKey: Self.defaultsKey
        )
    }

    /// nonisolated: pure UserDefaults read, safe to call from `sync` on any hop.
    nonisolated static func load() -> Set<Int> {
        let raw = UserDefaults.standard.array(forKey: defaultsKey) as? [Int] ?? []
        return Set(raw)
    }
}
