//
//  LibrarySyncActor.swift
//  drone
//
//  Background library sync. The heavy part of a sync — paging the album list,
//  upserting SwiftData rows, and saving — runs here on a @ModelActor's private
//  background context so a large (e.g. first-run) sync never hitches the UI.
//  `Server.sync` keeps the cheap main-actor work (scan gate, resolving enabled
//  folders, recording `lastScan`) and delegates the rest to this actor.
//

import CryptoKit
import Foundation
import SwiftData

/// Sendable snapshot of a server connection plus the subset of Subsonic
/// endpoints the background sync needs. Exists so `LibrarySyncActor` can make
/// network calls off the main actor without capturing the non-Sendable
/// `Server` @Model. The networking mirrors `Server`'s generic `apiCall`; it's
/// deliberately a small, self-contained copy of just the sync-path endpoints
/// rather than a refactor of every `Server` call site.
struct SubsonicClient: Sendable {
    let baseURL: String
    let username: String
    let password: String
    let version: String
    let client: String
    let format: String

    private func salter() -> String {
        let letters = Array(
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
        )
        return String((0..<15).map { _ in letters.randomElement() ?? "a" })
    }

    private func md5(from string: String) -> String {
        let data = Data(string.utf8)
        return Insecure.MD5.hash(data: data)
            .withUnsafeBytes { Data($0) }
            .hexEncodedString
    }

    private func apiCall<T: Codable>(
        endpoint: String,
        params: [URLQueryItem] = []
    ) async throws -> T? {
        let salt = salter()
        let token = md5(from: "\(password)\(salt)")

        var components = URLComponents(string: baseURL)
        components?.path = "/rest/\(endpoint)"

        var queryItems = [
            URLQueryItem(name: "u", value: username),
            URLQueryItem(name: "t", value: token),
            URLQueryItem(name: "s", value: salt),
            URLQueryItem(name: "v", value: version),
            URLQueryItem(name: "c", value: client),
            URLQueryItem(name: "f", value: format),
        ]
        queryItems.append(contentsOf: params)
        components?.queryItems = queryItems

        guard let finalURL = components?.url else { throw URLError(.badURL) }

        let (data, _) = try await URLSession.shared.data(from: finalURL)
        let decoded = try JSONDecoder().decode(TopLevel<T>.self, from: data)

        if let error = decoded.subsonicResponse.error {
            throw SubsonicAPIError.serverError(
                code: error.code,
                message: error.message
            )
        }
        return decoded.subsonicResponse.data
    }

    func getAlbumList(
        type: String = "newest",
        size: Int = 50,
        offset: Int = 0,
        musicFolderId: Int? = nil
    ) async throws -> AlbumList {
        var params = [
            URLQueryItem(name: "type", value: type),
            URLQueryItem(name: "size", value: size.description),
            URLQueryItem(name: "offset", value: offset.description),
        ]
        if let musicFolderId {
            params.append(
                URLQueryItem(name: "musicFolderId", value: musicFolderId.description)
            )
        }
        return try await apiCall(endpoint: "getAlbumList", params: params)
            ?? AlbumList(album: [])
    }

    func getArtists() async throws -> ArtistsResponse {
        return try await apiCall(endpoint: "getArtists")
            ?? ArtistsResponse(index: [])
    }

    func getStarred2() async throws -> Starred2Response {
        return try await apiCall(endpoint: "getStarred2")
            ?? Starred2Response()
    }
}

/// Owns a private background `ModelContext` (via `@ModelActor`) and performs the
/// incremental album/artist upsert off the main actor. Saves made here
/// propagate to the main context's `@Query`s through the shared container.
@ModelActor
actor LibrarySyncActor {
    /// Runs the full upsert for the given folders, using `client` for
    /// networking. The server's last-scan time is resolved by the caller (which
    /// already fetched scan status for the skip gate) and is not needed here.
    func performSync(
        client: SubsonicClient,
        folderIds: [Int?]
    ) async throws {
        // Favorites authority: fetch the starred set once and use it to drive
        // `album.starred`, rather than trusting each `getAlbumList` row. The list
        // endpoint's `starred` can be stale relative to a star the user just made
        // (optimistically) right before this sync, so using it per-row would
        // silently revert that heart. getStarred2 is the canonical favorites list.
        // `nil` means the fetch failed; in that case we leave existing rows'
        // `starred` untouched rather than wrongly clearing hearts.
        let starredAlbumIDs: Set<String>? = (try? await client.getStarred2())
            .map { Set($0.album.map(\.id)) }

        // --- Albums: incremental upsert keyed by id ---
        // Upserting (rather than wipe-and-reinsert) preserves object identity,
        // which keeps @Query churn — and therefore cover-art refetching — to a
        // minimum, and preserves local starred/rating edits between syncs.
        let existingAlbums = (try? modelContext.fetch(FetchDescriptor<Album>())) ?? []
        var albumsByID = Dictionary(
            existingAlbums.map { ($0.id, $0) },
            uniquingKeysWith: { a, _ in a }
        )
        // Union of present ids across *all* enabled folders — collected fully
        // before any delete, so syncing folder B never deletes folder A's rows.
        var presentAlbumIDs = Set<String>()

        for folderId in folderIds {
            var offset = 0
            var albumList = try await client.getAlbumList(
                size: 200, offset: offset, musicFolderId: folderId
            )
            while !albumList.isEmpty {
                for albumData in albumList.album {
                    presentAlbumIDs.insert(albumData.id)
                    upsertAlbum(
                        albumData,
                        into: &albumsByID,
                        starredAlbumIDs: starredAlbumIDs
                    )
                }
                try modelContext.save()
                offset += 200
                albumList = try await client.getAlbumList(
                    size: 200, offset: offset, musicFolderId: folderId
                )
            }
        }

        for (id, album) in albumsByID where !presentAlbumIDs.contains(id) {
            modelContext.delete(album)
        }
        try modelContext.save()

        // --- Artists: same incremental approach (key = server artist id) ---
        let existingArtists = (try? modelContext.fetch(FetchDescriptor<Artist>())) ?? []
        var artistsByID = Dictionary(
            existingArtists.map { ($0.id, $0) },
            uniquingKeysWith: { a, _ in a }
        )
        var presentArtistIDs = Set<String>()

        let artistsResponse = try await client.getArtists()
        for index in artistsResponse.index {
            for artistInfo in index.artist {
                presentArtistIDs.insert(artistInfo.id)
                if let existing = artistsByID[artistInfo.id] {
                    existing.name = artistInfo.name
                    existing.sortName = artistInfo.name
                } else {
                    let artist = Artist(
                        artistID: artistInfo.id,
                        name: artistInfo.name,
                        coverArt: "",
                        albumCount: 0,
                        artistImageUrl: "",
                        musicBrainzId: "",
                        sortName: artistInfo.name
                    )
                    modelContext.insert(artist)
                    artistsByID[artistInfo.id] = artist
                }
            }
        }
        for (id, artist) in artistsByID where !presentArtistIDs.contains(id) {
            modelContext.delete(artist)
        }
        try modelContext.save()
    }

    /// Creates or updates a local `Album` from a server `AlbumListResponse`,
    /// keyed by id.
    ///
    /// Favorites/ratings are deliberately NOT taken from the per-row
    /// `getAlbumList` payload for existing rows, because that payload can lag a
    /// star/rating the user just made optimistically and would silently revert
    /// it. Instead:
    ///   - `starred` is reconciled from `getStarred2` (the canonical favorites
    ///     list) via `starredAlbumIDs`. When that set is `nil` (fetch failed) the
    ///     existing row's `starred` is left as-is.
    ///   - `userRating` is only seeded on INSERT; for existing rows it's owned by
    ///     the dedicated setRating flow and never overwritten here.
    private func upsertAlbum(
        _ albumData: AlbumListResponse,
        into albumsByID: inout [String: Album],
        starredAlbumIDs: Set<String>?
    ) {
        if let album = albumsByID[albumData.id] {
            album.albumId = albumData.id
            album.parent = albumData.parent ?? ""
            album.isDir = albumData.isDir ?? true
            album.title = albumData.title ?? albumData.name
            album.name = albumData.name
            album.album = albumData.album ?? albumData.name
            album.artist = albumData.artist
            album.year = albumData.year ?? 0
            album.genre = albumData.genre ?? ""
            album.coverArt = albumData.coverArt ?? ""
            album.duration = Float(albumData.duration ?? 0)
            album.artistId = albumData.artistId ?? ""
            album.musicBrainzId = albumData.musicBrainzId ?? ""
            album.sortName = albumData.sortName ?? albumData.name
            album.displayAlbumArtist = albumData.displayAlbumArtist ?? albumData.artist
            album.created = albumData.createdDate ?? album.created
            // Only reconcile starred when we have the authoritative set.
            if let starredAlbumIDs {
                album.starred = starredAlbumIDs.contains(albumData.id)
            }
            // userRating intentionally left untouched on existing rows.
        } else {
            let album = Album(
                id: albumData.id,
                albumId: albumData.id,
                parent: albumData.parent ?? "",
                isDir: albumData.isDir ?? true,
                title: albumData.title ?? albumData.name,
                name: albumData.name,
                album: albumData.album ?? albumData.name,
                artist: albumData.artist,
                year: albumData.year ?? 0,
                genre: albumData.genre ?? "",
                coverArt: albumData.coverArt ?? "",
                duration: Float(albumData.duration ?? 0),
                artistId: albumData.artistId ?? "",
                musicBrainzId: albumData.musicBrainzId ?? "",
                sortName: albumData.sortName ?? albumData.name,
                displayAlbumArtist: albumData.displayAlbumArtist ?? albumData.artist,
                created: albumData.createdDate ?? Date(),
                // New row: prefer the authoritative starred set; if it's
                // unavailable, fall back to the list payload's own flag.
                starred: starredAlbumIDs?.contains(albumData.id)
                    ?? (albumData.starred != nil),
                userRating: albumData.userRating ?? 0
            )
            modelContext.insert(album)
            albumsByID[albumData.id] = album
        }
    }
}
