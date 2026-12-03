//
//  Server.swift
//  drone
//
//  Created by Anthony on 9/4/25.
//

import CryptoKit
import Foundation
import SwiftData
import os

@Model
final class Server: ObservableObject {
    var baseURL: String
    var name: String
    var username: String
    var password: String
    var provider: String
    var status: String
    var lastScan: TimeInterval

    @Attribute(.ephemeral) var isLoading: Bool = false

    static let logger = Logger()
    private final var version = "1.16.1"
    private final var client = "Drone"
    private final var format = "json"

    init() {
        self.baseURL = ""
        self.name = ""
        self.username = ""
        self.password = ""
        self.provider = ""
        self.status = ""
        self.lastScan = 0
    }

    init(url: String, username: String, password: String, name: String) {
        self.baseURL = Server.validateURL(url: url)
        self.username = username
        self.password = password
        self.name = name
        self.provider = ""
        self.status = ""
        self.lastScan = 0
    }

    func getIsloading() -> Bool {
        return self.isLoading
    }

    private static func validateURL(url: String) -> String {
        if url.isEmpty { return "" }
        if url.starts(with: /https?:\/\//) {
            return url
        }
        if url.contains(":") {
            return "http://" + url
        }
        return "https://" + url
    }

    private func salter() -> String {
        let letters = Array(
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
        )
        return String((0..<15).map { _ in letters.randomElement() ?? "a" })
    }

    private func md5(from string: String) -> String {
        let data = Data(string.utf8)
        let hash = Insecure.MD5.hash(data: data)
            .withUnsafeBytes { Data($0) }
            .hexEncodedString

        return hash
    }

    func updateConnection(
        url: String,
        username: String,
        password: String,
        name: String
    ) {
        self.baseURL = Server.validateURL(url: url)
        self.username = username
        self.password = password
        self.name = name
    }

    // Generic API call helper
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

        guard let finalURL = components?.url else {
            throw URLError(.badURL)
        }

        Server.logger.debug("Requesting: \(finalURL.absoluteString)")

        let (data, _) = try await URLSession.shared.data(from: finalURL)
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(TopLevel<T>.self, from: data)

        if let error = decoded.subsonicResponse.error {
            Server.logger.debug(
                "subsonic api error: { code: \(error.code), message: \(error.message) }"
            )
            throw SubsonicAPIError.serverError(
                code: error.code,
                message: error.message
            )
        }

        return decoded.subsonicResponse.data
    }

    func streamURL(for songID: String) -> URL? {
        let salt = salter()
        let token = md5(from: "\(password)\(salt)")
        var components = URLComponents(string: baseURL)
        components?.path = "/rest/stream"

        // User-selectable streaming quality. Default is raw/unlimited, so audio
        // stays lossless (protecting the EQ's source) until the user opts into
        // transcoding in Settings → Playback.
        let streaming = StreamingSettingsStore.load()
        var items = [
            URLQueryItem(name: "id", value: songID),
            URLQueryItem(name: "u", value: username),
            URLQueryItem(name: "t", value: token),
            URLQueryItem(name: "s", value: salt),
            URLQueryItem(name: "v", value: version),
            URLQueryItem(name: "c", value: client),
            URLQueryItem(name: "format", value: streaming.format),
        ]
        // maxBitRate only has effect when transcoding; omit it for raw.
        if streaming.bitRateApplies, streaming.maxBitRate > 0 {
            items.append(
                URLQueryItem(name: "maxBitRate", value: "\(streaming.maxBitRate)")
            )
        }
        components?.queryItems = items
        return components?.url
    }
    
    /// Builds the authenticated `getCoverArt` URL. Separated from the download
    /// so callers can capture the resulting `URL` (a Sendable value) in the
    /// `ImageCacheManager` fetch closure without capturing non-Sendable `Server`.
    func coverArtURL(id: String, size: Int = 300) -> URL? {
        let salt = salter()
        let token = md5(from: "\(password)\(salt)")
        var components = URLComponents(string: baseURL)
        components?.path = "/rest/getCoverArt"
        components?.queryItems = [
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "size", value: "\(size)"),
            URLQueryItem(name: "u", value: username),
            URLQueryItem(name: "t", value: token),
            URLQueryItem(name: "s", value: salt),
            URLQueryItem(name: "v", value: version),
            URLQueryItem(name: "c", value: client),
        ]
        return components?.url
    }

    func ping() async throws -> SubsonicResponse<PingResponse>? {
        let salt = salter()
        let token = md5(from: "\(password)\(salt)")

        var components = URLComponents(string: baseURL)
        components?.path = "/rest/ping"
        components?.queryItems = [
            URLQueryItem(name: "u", value: username),
            URLQueryItem(name: "t", value: token),
            URLQueryItem(name: "s", value: salt),
            URLQueryItem(name: "v", value: version),
            URLQueryItem(name: "c", value: client),
            URLQueryItem(name: "f", value: format),
        ]

        guard let finalURL = components?.url else {
            throw URLError(.badURL)
        }

        let (data, _) = try await URLSession.shared.data(from: finalURL)
        let decoded = try JSONDecoder().decode(
            TopLevel<PingResponse>.self,
            from: data
        )
        return decoded.subsonicResponse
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
        // Client-side library filter: when a folder id is supplied, the server
        // only returns albums from that library.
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

    func getGenres() async throws -> GenresResponse {
        return try await apiCall(endpoint: "getGenres")
            ?? GenresResponse(genre: [])
    }

    func getRandomSongs(size: Int = 500) async throws -> SongsResponse {
        return try await apiCall(
            endpoint: "getRandomSongs",
            params: [URLQueryItem(name: "size", value: size.description)]
        ) ?? SongsResponse(song: [])
    }

    func search3(songCount: Int = 100, songOffset: Int = 0) async throws -> SearchResult3 {
        return try await apiCall(
            endpoint: "search3",
            params: [
                URLQueryItem(name: "query", value: ""),
                URLQueryItem(name: "artistCount", value: "0"),
                URLQueryItem(name: "albumCount", value: "0"),
                URLQueryItem(name: "songCount", value: songCount.description),
                URLQueryItem(name: "songOffset", value: songOffset.description),
            ]
        ) ?? SearchResult3()
    }

    // Songs are not persisted locally, so song search goes to the server.
    // Artists and albums are searched locally against SwiftData, so their
    // counts are intentionally 0 here (SearchResult3 still decodes them if a
    // caller later raises these counts).
    func search3(query: String, songCount: Int = 25) async throws -> SearchResult3 {
        return try await apiCall(
            endpoint: "search3",
            params: [
                URLQueryItem(name: "query", value: query),
                URLQueryItem(name: "artistCount", value: "0"),
                URLQueryItem(name: "albumCount", value: "0"),
                URLQueryItem(name: "songCount", value: songCount.description),
                URLQueryItem(name: "songOffset", value: "0"),
            ]
        ) ?? SearchResult3()
    }

    // Retrives information from single album
    func getAlbum(albumId: String) async throws -> SongsResponse {
        return try await apiCall(
            endpoint: "getAlbum",
            params: [URLQueryItem(name: "id", value: albumId)]
        ) ?? SongsResponse(song: [])
    }

    // MARK: - Playlists

    func getPlaylists() async throws -> PlaylistsResponse {
        return try await apiCall(endpoint: "getPlaylists")
            ?? PlaylistsResponse()
    }

    /// Returns a single playlist with its `entry` songs populated.
    func getPlaylist(id: String) async throws -> PlaylistResponse? {
        return try await apiCall(
            endpoint: "getPlaylist",
            params: [URLQueryItem(name: "id", value: id)]
        )
    }

    /// Creates a playlist. The response echoes the created playlist, but callers
    /// typically just re-fetch the list afterwards.
    func createPlaylist(name: String, songIds: [String] = []) async throws {
        var params = [URLQueryItem(name: "name", value: name)]
        params.append(contentsOf: songIds.map { URLQueryItem(name: "songId", value: $0) })
        // Subsonic returns the new playlist object under the `playlist` key.
        let _: PlaylistResponse? = try await apiCall(
            endpoint: "createPlaylist",
            params: params
        )
    }

    /// Updates an existing playlist. All parameters past `playlistId` are
    /// optional so the same method serves rename, comment edits, adding songs,
    /// and removing songs (by current index).
    func updatePlaylist(
        playlistId: String,
        name: String? = nil,
        comment: String? = nil,
        songIdsToAdd: [String] = [],
        songIndexesToRemove: [Int] = []
    ) async throws {
        var params = [URLQueryItem(name: "playlistId", value: playlistId)]
        if let name { params.append(URLQueryItem(name: "name", value: name)) }
        if let comment { params.append(URLQueryItem(name: "comment", value: comment)) }
        params.append(
            contentsOf: songIdsToAdd.map {
                URLQueryItem(name: "songIdToAdd", value: $0)
            }
        )
        params.append(
            contentsOf: songIndexesToRemove.map {
                URLQueryItem(name: "songIndexToRemove", value: $0.description)
            }
        )
        // updatePlaylist returns an empty subsonic-response; decode to Ping to
        // satisfy the generic helper without needing a payload.
        let _: PingResponse? = try await apiCall(
            endpoint: "updatePlaylist",
            params: params
        )
    }

    func deletePlaylist(id: String) async throws {
        let _: PingResponse? = try await apiCall(
            endpoint: "deletePlaylist",
            params: [URLQueryItem(name: "id", value: id)]
        )
    }

    // MARK: - Favorites (star / unstar)

    /// Stars a song (`id`), album (`albumId`), or artist (`artistId`). Pass only
    /// the one that applies; Subsonic ignores the others.
    func star(id: String? = nil, albumId: String? = nil, artistId: String? = nil)
        async throws
    {
        try await starCall(endpoint: "star", id: id, albumId: albumId, artistId: artistId)
    }

    func unstar(id: String? = nil, albumId: String? = nil, artistId: String? = nil)
        async throws
    {
        try await starCall(endpoint: "unstar", id: id, albumId: albumId, artistId: artistId)
    }

    private func starCall(
        endpoint: String, id: String?, albumId: String?, artistId: String?
    ) async throws {
        var params: [URLQueryItem] = []
        if let id { params.append(URLQueryItem(name: "id", value: id)) }
        if let albumId { params.append(URLQueryItem(name: "albumId", value: albumId)) }
        if let artistId { params.append(URLQueryItem(name: "artistId", value: artistId)) }
        let _: PingResponse? = try await apiCall(endpoint: endpoint, params: params)
    }

    /// Favorites view backing data: `{ artist:[], album:[], song:[] }`.
    func getStarred2() async throws -> Starred2Response {
        return try await apiCall(endpoint: "getStarred2")
            ?? Starred2Response()
    }

    // MARK: - Ratings

    /// Sets a 0–5 star rating on a song or album. Rating 0 clears it.
    func setRating(id: String, rating: Int) async throws {
        let _: PingResponse? = try await apiCall(
            endpoint: "setRating",
            params: [
                URLQueryItem(name: "id", value: id),
                URLQueryItem(name: "rating", value: rating.description),
            ]
        )
    }

    // MARK: - Scrobble

    /// Reports a play to the server (updates play counts / "recently played" and
    /// forwards to Last.fm / ListenBrainz if configured). `submission=false`
    /// marks "now playing"; `submission=true` records a completed play.
    func scrobble(id: String, submission: Bool) async throws {
        let _: PingResponse? = try await apiCall(
            endpoint: "scrobble",
            params: [
                URLQueryItem(name: "id", value: id),
                URLQueryItem(name: "submission", value: submission ? "true" : "false"),
            ]
        )
    }

    // MARK: - Music Folders

    /// Lists the server's top-level music folders ("libraries"). Used to drive
    /// the client-side library include/exclude filter. Note: Subsonic/Navidrome
    /// has no API to enable/disable a library server-side — browsing is filtered
    /// client-side by passing `musicFolderId` to list endpoints (see `sync`).
    func getMusicFolders() async throws -> MusicFoldersResponse {
        return try await apiCall(endpoint: "getMusicFolders")
            ?? MusicFoldersResponse()
    }

    // MARK: - Scan status

    /// Returns the server's library scan status. `lastScan` is an ISO-8601
    /// timestamp of the last completed scan, which `sync` uses to skip work when
    /// nothing has changed since the previous local sync.
    func getScanStatus() async throws -> ScanStatus? {
        return try await apiCall(endpoint: "getScanStatus")
    }


    /// Determines the per-folder ids to pass to the list endpoints during sync.
    /// Returns `[nil]` (a single unfiltered pull) when the server exposes zero
    /// or one folder, or when the user hasn't made an explicit selection — in
    /// those cases filtering adds nothing. Otherwise returns the enabled folder
    /// ids. Degrades gracefully if `getMusicFolders` is unsupported.
    private func enabledMusicFolderIds() async throws -> [Int?] {
        let folders: [MusicFolderResponse]
        do {
            folders = try await getMusicFolders().musicFolder
        } catch {
            // Endpoint unsupported / errored: fall back to an unfiltered sync.
            Server.logger.debug(
                "getMusicFolders failed, syncing all: \(error.localizedDescription)"
            )
            return [nil]
        }

        guard folders.count > 1 else { return [nil] }

        let enabled = LibrarySettingsStore.load()
        // Empty set = no explicit choice → include every folder (unfiltered).
        guard !enabled.isEmpty else { return [nil] }

        let ids = folders.map(\.id).filter { enabled.contains($0) }
        // If the explicit selection matches everything, skip per-folder passes.
        if ids.count == folders.count { return [nil] }
        return ids.isEmpty ? [nil] : ids.map { Optional($0) }
    }

    /// UserDefaults key under which we persist a signature of the enabled-folder
    /// selection at the time of the last successful sync. The skip gate compares
    /// the current selection against this so toggling libraries forces a resync.
    private static let folderSignatureKey = "library.lastSyncedFolderSignature"

    /// A stable signature of the currently-enabled library-folder selection.
    /// Empty set ("all enabled") and an explicit set both map to a distinct
    /// string, so any change to the selection changes the signature.
    private static func folderSelectionSignature() -> String {
        LibrarySettingsStore.load().sorted().map(String.init).joined(separator: ",")
    }

    /// Returns true when a sync can be skipped because the server hasn't
    /// rescanned since our last successful local sync, the enabled-folder
    /// selection is unchanged, AND we already have data locally. Safe to call
    /// before an auto-sync-on-launch. A `force` sync (the manual Sync button)
    /// should bypass this.
    ///
    /// Takes the already-fetched `scanStatus` so `sync` fetches it exactly once
    /// (it's reused as the `lastScan` baseline too).
    ///
    /// The gate is conservative: any uncertainty (no scan status, unparseable
    /// timestamp, empty local store, changed folder selection) returns `false`
    /// so we sync rather than risk showing a stale/empty library.
    @MainActor
    func canSkipSync(modelContext: ModelContext, scanStatus: ScanStatus?) -> Bool {
        guard lastScan > 0 else { return false }  // never synced successfully

        // A changed library-folder selection must force a resync: disabling a
        // folder means stale albums would otherwise linger, and enabling one
        // means missing albums, even if the server hasn't rescanned.
        let storedSignature = UserDefaults.standard.string(forKey: Self.folderSignatureKey)
        guard storedSignature == Self.folderSelectionSignature() else { return false }

        // Local store must be non-empty — otherwise there's nothing to show and
        // we must sync regardless of scan timestamps.
        var descriptor = FetchDescriptor<Album>()
        descriptor.fetchLimit = 1
        let hasAlbums = (try? modelContext.fetch(descriptor).isEmpty == false) ?? false
        guard hasAlbums else { return false }

        guard let serverScan = scanStatus?.lastScanDate else { return false }

        // Skip only when the server's last scan is no newer than what we synced.
        return serverScan.timeIntervalSince1970 <= lastScan
    }

    /// Sendable snapshot of this server's connection, handed to
    /// `LibrarySyncActor` so the background sync can make network calls off the
    /// main actor without capturing the non-Sendable `Server` @Model.
    private func makeClient() -> SubsonicClient {
        SubsonicClient(
            baseURL: baseURL,
            username: username,
            password: password,
            version: version,
            client: client,
            format: format
        )
    }

    @MainActor
    func sync(modelContext: ModelContext, force: Bool = false) async {
        if baseURL.isEmpty { return }

        // Fetch scan status exactly once: it drives both the skip decision and
        // the `lastScan` baseline we record on success. (Captured up front so a
        // scan completing mid-sync isn't silently adopted as "already synced".)
        let scanStatus = try? await getScanStatus()

        // Scan gate: bail early when nothing changed server-side since our last
        // sync (and the folder selection is unchanged). This makes
        // auto-sync-on-launch cheap and, crucially, avoids the @Query churn (and
        // cover-art refetch) a no-op resync would cause.
        if !force, canSkipSync(modelContext: modelContext, scanStatus: scanStatus) {
            Server.logger.info("Sync skipped: library unchanged since last scan")
            return
        }

        self.isLoading = true
        defer { self.isLoading = false }

        do {
            // Resolve which libraries to sync (cheap: at most one
            // getMusicFolders call). Subsonic can't disable a library
            // server-side, so we filter client-side by passing `musicFolderId`
            // per enabled folder; `nil` means a single unfiltered pull.
            let folderIds = try await enabledMusicFolderIds()

            // Hand the heavy work (paging + upsert + save) to a background
            // ModelActor so a large sync doesn't hitch the UI. We only return to
            // the main actor to record `lastScan`; the actor's saves propagate
            // to the main context's @Query views through the shared container.
            let syncActor = LibrarySyncActor(modelContainer: modelContext.container)
            try await syncActor.performSync(
                client: makeClient(),
                folderIds: folderIds
            )

            // Record the server's scan time so the next launch can skip if
            // nothing changed. Fall back to "now" if the server didn't report a
            // parseable timestamp (still monotonic enough to gate most resyncs).
            lastScan = scanStatus?.lastScanDate?.timeIntervalSince1970
                ?? Date().timeIntervalSince1970
            // Record the folder selection this sync covered so a later toggle
            // forces a resync (see canSkipSync).
            UserDefaults.standard.set(
                Self.folderSelectionSignature(), forKey: Self.folderSignatureKey
            )
            // Persist `lastScan` immediately so the skip-gate baseline survives
            // even if SwiftData autosave hasn't flushed yet.
            try? modelContext.save()

            Server.logger.info("Sync complete")
        } catch {
            Server.logger.error("Sync failed: \(error.localizedDescription)")
        }
    }
}

enum SubsonicAPIError: Error, LocalizedError {
    case serverError(code: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .serverError(let code, let message):
            return "Subsonic error \(code): \(message)"
        }
    }
}

extension Data {
    var hexEncodedString: String {
        map { String(format: "%02hhx", $0) }.joined()
    }
}
