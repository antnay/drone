//
//  SubSonicResponse.swift
//  drone
//
//  Created by Anthony on 9/17/25.
//

import Foundation

struct SubsonicResponse<T: Codable>: Codable {
    let status: String
    let version: String
    let type: String
    let serverVersion: String
    let openSubsonic: Bool
    let error: SubsonicError?
    let data: T?

    enum CodingKeys: String, CodingKey {
        case status, version, type, serverVersion, openSubsonic, error
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        status = try container.decode(String.self, forKey: .status)
        version = try container.decode(String.self, forKey: .version)
        type = try container.decode(String.self, forKey: .type)
        serverVersion = try container.decode(
            String.self, forKey: .serverVersion)
        openSubsonic = try container.decode(Bool.self, forKey: .openSubsonic)
        error = try? container.decode(SubsonicError.self, forKey: .error)

        let raw = try decoder.container(keyedBy: DynamicCodingKey.self)
        let known = Set([
            "status", "version", "type", "serverVersion", "openSubsonic",
            "error",
        ])

        var found: T? = nil
        for key in raw.allKeys {
            if known.contains(key.stringValue) { continue }
            found = try? raw.decode(T.self, forKey: key)
            if found != nil { break }
        }
        data = found
    }

}

struct TopLevel<T: Codable>: Codable {
    let subsonicResponse: SubsonicResponse<T>

    enum CodingKeys: String, CodingKey {
        case subsonicResponse = "subsonic-response"
    }
}

struct SubsonicError: Codable {
    let code: Int
    let message: String
}

struct DynamicCodingKey: CodingKey {
    var stringValue: String
    init?(stringValue: String) { self.stringValue = stringValue }
    var intValue: Int? { nil }
    init?(intValue: Int) { nil }
}

struct PingResponse: Codable {
}

struct ArtistsResponse: Codable {
    let index: [ArtistIndex]
}

struct ArtistIndex: Codable {
    let name: String
    let artist: [ArtistInfo]
}

struct AlbumList: Codable {
    let album: [AlbumListResponse]

    var count: Int {
        return album.count
    }

    var isEmpty: Bool {
        return album.isEmpty
    }
}

struct AlbumListResponse: Codable, Identifiable {
    let id: String
    let parent: String?
    let isDir: Bool?
    let title: String?
    let name: String
    let album: String?
    let artist: String
    let year: Int?
    let genre: String?
    let coverArt: String?
    let duration: Int?
    let created: String?
    let artistId: String?
    let songCount: Int?
    let isVideo: Bool?
    let bpm: Int?
    let comment: String?
    let sortName: String?
    let mediaType: String?
    let musicBrainzId: String?
    let isrc: [String]?
    let genres: [Genre]?
    let replayGain: ReplayGain?
    let channelCount: Int?
    let samplingRate: Int?
    let bitDepth: Int?
    let moods: [String]?
    let artists: [ArtistInfo]?
    let displayArtist: String?
    let albumArtists: [ArtistInfo]?
    let displayAlbumArtist: String?
    let contributors: [Contributor]?
    let displayComposer: String?
    let explicitStatus: String?
    // Favorite / rating state (OpenSubsonic). `starred` is an ISO date string
    // when the album is favorited, absent otherwise.
    let starred: String?
    let userRating: Int?

    var createdDate: Date? {
        guard let created = created else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [
            .withInternetDateTime, .withFractionalSeconds,
        ]
        return formatter.date(from: created)
    }

    var formattedDuration: String {
        guard let duration = duration else { return "0:00" }
        let minutes = duration / 60
        let seconds = duration % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

struct Genre: Codable {
    let name: String
}

struct GenresResponse: Codable {
    let genre: [Genre]
}

struct SongsResponse: Codable {
    let song: [SongResponse]
}

struct SongResponse: Codable, Identifiable {
    let id: String
    let parent: String?
    let title: String
    let album: String?
    let artist: String
    let isDir: Bool
    let coverArt: String?
    let created: String?
    let duration: Int?
    let bitRate: Int?
    let track: Int?
    let year: Int?
    let genre: String?
    let size: Int?
    let suffix: String?
    let contentType: String?
    let isVideo: Bool?
    let path: String?
    let albumId: String?
    let artistId: String?
    let type: String?
    let discNumber: Int?
    // Favorite / rating state (OpenSubsonic). `starred` is an ISO date string
    // when the song is favorited, absent otherwise.
    let starred: String?
    let userRating: Int?
}

struct SearchResult3: Codable {
    let artist: [ArtistInfo]
    let album: [AlbumListResponse]
    let song: [SongResponse]

    enum CodingKeys: String, CodingKey {
        case artist, album, song
    }

    init(
        artist: [ArtistInfo] = [],
        album: [AlbumListResponse] = [],
        song: [SongResponse] = []
    ) {
        self.artist = artist
        self.album = album
        self.song = song
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // SubsonicResponse resolves its payload by trying to decode each unknown
        // top-level key into T and taking the first that succeeds; without a
        // guard an unrelated non-empty object could decode into an all-empty
        // SearchResult3 and win over the real `searchResult3` key. Reject
        // objects that carry keys but none of ours (a genuinely empty
        // `searchResult3: {}` has no keys and is still accepted as "no results").
        let keys: Set<String> = Set(container.allKeys.map { $0.stringValue })
        if !keys.isEmpty, keys.isDisjoint(with: ["artist", "album", "song"]) {
            throw DecodingError.keyNotFound(
                CodingKeys.song,
                DecodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: "Not a searchResult3 payload"
                )
            )
        }
        self.artist =
            try container.decodeIfPresent([ArtistInfo].self, forKey: .artist)
            ?? []
        self.album =
            try container.decodeIfPresent([AlbumListResponse].self, forKey: .album)
            ?? []
        self.song =
            try container.decodeIfPresent([SongResponse].self, forKey: .song)
            ?? []
    }
}

struct ReplayGain: Codable {
}

struct Contributor: Codable {
    let role: String?
    let artist: ArtistInfo?
}

struct ArtistInfo: Codable, Identifiable {
    let id: String
    let name: String
}

struct ScanStatus: Codable {
    let scanning: Bool
    let count: Int
    // Fields past `scanning`/`count` are OpenSubsonic extensions that not every
    // server (or scan state) populates, so they're optional. `lastScan` is the
    // ISO-8601 timestamp of the last completed scan — the signal `sync` gates on.
    let folderCount: Int?
    let lastScan: String?
    let scanType: String?
    let elapsedTime: Int?

    enum CodingKeys: String, CodingKey {
        case scanning, count, folderCount, lastScan, scanType, elapsedTime
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // `scanning` is the one field every Subsonic server returns; requiring it
        // (via `decode`, not `decodeIfPresent`) keeps the SubsonicResponse key
        // probe from matching an unrelated top-level object into ScanStatus.
        self.scanning = try c.decode(Bool.self, forKey: .scanning)
        self.count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
        self.folderCount = try c.decodeIfPresent(Int.self, forKey: .folderCount)
        self.lastScan = try c.decodeIfPresent(String.self, forKey: .lastScan)
        self.scanType = try c.decodeIfPresent(String.self, forKey: .scanType)
        self.elapsedTime = try c.decodeIfPresent(Int.self, forKey: .elapsedTime)
    }

    /// Parses `lastScan` into a `Date`. OpenSubsonic emits RFC-3339/ISO-8601;
    /// we try with and without fractional seconds.
    var lastScanDate: Date? {
        guard let lastScan else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFraction.date(from: lastScan) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: lastScan)
    }
}

// MARK: - Playlists

/// Payload for `getPlaylists` → `{ playlist: [...] }`.
struct PlaylistsResponse: Codable {
    let playlist: [PlaylistResponse]

    init(playlist: [PlaylistResponse] = []) {
        self.playlist = playlist
    }
}

/// A single playlist, as returned by both `getPlaylists` (no entries) and
/// `getPlaylist` (with `entry` populated). All fields past `id`/`name` are
/// optional, so the custom decoder rejects foreign objects — see below — to
/// avoid winning the `SubsonicResponse` key-probe against the real key.
struct PlaylistResponse: Codable, Identifiable {
    let id: String
    let name: String
    let comment: String?
    let owner: String?
    let `public`: Bool?
    let songCount: Int?
    let duration: Int?
    let created: String?
    let changed: String?
    let coverArt: String?
    let entry: [SongResponse]?

    enum CodingKeys: String, CodingKey {
        case id, name, comment, owner, `public`, songCount, duration
        case created, changed, coverArt, entry
    }

    init(
        id: String, name: String, comment: String? = nil, owner: String? = nil,
        public: Bool? = nil, songCount: Int? = nil, duration: Int? = nil,
        created: String? = nil, changed: String? = nil, coverArt: String? = nil,
        entry: [SongResponse]? = nil
    ) {
        self.id = id
        self.name = name
        self.comment = comment
        self.owner = owner
        self.`public` = `public`
        self.songCount = songCount
        self.duration = duration
        self.created = created
        self.changed = changed
        self.coverArt = coverArt
        self.entry = entry
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // `id` and `name` are required for a real playlist; their absence means
        // SubsonicResponse probed an unrelated top-level object into us. decode
        // (not decodeIfPresent) throws in that case so the probe moves on.
        self.id = try container.decode(String.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.comment = try container.decodeIfPresent(String.self, forKey: .comment)
        self.owner = try container.decodeIfPresent(String.self, forKey: .owner)
        self.`public` = try container.decodeIfPresent(Bool.self, forKey: .public)
        self.songCount = try container.decodeIfPresent(Int.self, forKey: .songCount)
        self.duration = try container.decodeIfPresent(Int.self, forKey: .duration)
        self.created = try container.decodeIfPresent(String.self, forKey: .created)
        self.changed = try container.decodeIfPresent(String.self, forKey: .changed)
        self.coverArt = try container.decodeIfPresent(String.self, forKey: .coverArt)
        self.entry = try container.decodeIfPresent([SongResponse].self, forKey: .entry)
    }
}

// MARK: - Starred (Favorites)

/// Payload for `getStarred2` → `{ artist:[], album:[], song:[] }`. Mirrors the
/// defensive decode of `SearchResult3`: an all-optional payload could otherwise
/// greedily match an unrelated top-level key during SubsonicResponse probing.
struct Starred2Response: Codable {
    let artist: [ArtistInfo]
    let album: [AlbumListResponse]
    let song: [SongResponse]

    enum CodingKeys: String, CodingKey {
        case artist, album, song
    }

    init(
        artist: [ArtistInfo] = [],
        album: [AlbumListResponse] = [],
        song: [SongResponse] = []
    ) {
        self.artist = artist
        self.album = album
        self.song = song
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let keys: Set<String> = Set(container.allKeys.map { $0.stringValue })
        if !keys.isEmpty, keys.isDisjoint(with: ["artist", "album", "song"]) {
            throw DecodingError.keyNotFound(
                CodingKeys.song,
                DecodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: "Not a starred2 payload"
                )
            )
        }
        self.artist =
            try container.decodeIfPresent([ArtistInfo].self, forKey: .artist) ?? []
        self.album =
            try container.decodeIfPresent([AlbumListResponse].self, forKey: .album) ?? []
        self.song =
            try container.decodeIfPresent([SongResponse].self, forKey: .song) ?? []
    }
}

// MARK: - Music Folders

/// Payload for `getMusicFolders` → `{ musicFolder: [{id, name}] }`.
struct MusicFoldersResponse: Codable {
    let musicFolder: [MusicFolderResponse]

    init(musicFolder: [MusicFolderResponse] = []) {
        self.musicFolder = musicFolder
    }
}

struct MusicFolderResponse: Codable, Identifiable {
    // Subsonic music-folder ids are integers in the JSON.
    let id: Int
    let name: String
}

