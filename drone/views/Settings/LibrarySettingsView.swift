//
//  LibrarySettingsView.swift
//  drone
//
//  "Libraries" settings tab: enable/disable the server's music folders.
//
//  IMPORTANT API LIMITATION: Subsonic/Navidrome has NO endpoint to enable or
//  disable a library server-side. The only lever is the optional `musicFolderId`
//  parameter on browse/list endpoints. So these toggles are a CLIENT-SIDE
//  include/exclude filter — the enabled set is stored in UserDefaults
//  (LibrarySettingsStore) and Server.sync only pulls albums from enabled
//  folders. Disabling a folder hides it from the next sync; it does not change
//  anything on the server. If the server exposes zero or one folder, the toggle
//  UI degrades to an explanatory message.
//

import SwiftUI

struct LibrarySettingsView: View {
    @EnvironmentObject var server: Server
    @Environment(\.modelContext) private var modelContext
    @StateObject private var store = LibrarySettingsStore()

    @State private var folders: [MusicFolderResponse] = []
    @State private var isLoading = true

    var body: some View {
        Form {
            Section("Libraries") {
                if isLoading {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Loading libraries…")
                            .foregroundStyle(.secondary)
                    }
                } else if folders.count <= 1 {
                    Text(
                        folders.isEmpty
                            ? "This server didn’t report any libraries, or the endpoint isn’t supported."
                            : "This server has a single library, so there’s nothing to filter."
                    )
                    .font(Design.Detail.Settings.subtextFont)
                    .foregroundStyle(Design.Detail.Settings.subtextStyle)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(folders) { folder in
                        Toggle(
                            folder.name,
                            isOn: Binding(
                                get: { store.isEnabled(folder.id) },
                                set: { newValue in
                                    store.setEnabled(
                                        newValue,
                                        folderId: folder.id,
                                        knownFolderIds: folders.map(\.id)
                                    )
                                }
                            )
                        )
                    }

                    Text(
                        "Disabled libraries are skipped on the next sync. This is a client-side filter — the server has no concept of enabled/disabled libraries."
                    )
                    .font(Design.Detail.Settings.subtextFont)
                    .foregroundStyle(Design.Detail.Settings.subtextStyle)
                    .fixedSize(horizontal: false, vertical: true)

                    Button("Sync Now", systemImage: "arrow.clockwise") {
                        // Force: the enabled-library selection may have changed
                        // even when the server hasn't rescanned, so bypass the
                        // scan gate to re-apply the filter.
                        Task { await server.sync(modelContext: modelContext, force: true) }
                    }
                    .disabled(server.isLoading)
                }
            }
        }
        .formStyle(.grouped)
        .padding(20)
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            folders = try await server.getMusicFolders().musicFolder
        } catch {
            Server.logger.error(
                "Load music folders failed: \(error.localizedDescription)"
            )
            folders = []
        }
    }
}
