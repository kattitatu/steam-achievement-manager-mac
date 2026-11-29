import SwiftUI

private enum AchievementFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case locked = "Locked"
    case unlocked = "Unlocked"

    var id: String { rawValue }
}

/// Shows one game's achievements and lets you queue changes, then apply them.
struct ManagerView: View {
    let gameName: String
    @StateObject private var store: AchievementStore
    @State private var search = ""
    @State private var filter: AchievementFilter = .all
    @State private var confirmApply = false

    init(appId: UInt32, gameName: String) {
        self.gameName = gameName
        _store = StateObject(wrappedValue: AchievementStore(appId: appId))
    }

    private var visible: [Achievement] {
        store.achievements.filter { achievement in
            switch filter {
            case .all: break
            case .locked: if store.wantedState(of: achievement) { return false }
            case .unlocked: if !store.wantedState(of: achievement) { return false }
            }
            guard !search.isEmpty else { return true }
            return achievement.title.localizedCaseInsensitiveContains(search)
                || achievement.detail.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        Group {
            switch store.state {
            case .loading:
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Connecting to Steam…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                    Text(message).multilineTextAlignment(.center).frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                achievementsView
            }
        }
        .navigationTitle("\(gameName) – Achievements")
        .task { await store.start() }
    }

    private var achievementsView: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if store.achievements.isEmpty {
                Text("This game doesn't report any achievements.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(visible) { achievement in
                    AchievementRow(
                        achievement: achievement,
                        icon: store.icons[achievement.id],
                        isOn: Binding(
                            get: { store.wantedState(of: achievement) },
                            set: { store.setWanted($0, for: achievement) }
                        ),
                        isPending: store.pending[achievement.id] != nil
                    )
                }
                .listStyle(.inset)
            }
            Divider()
            footer
        }
        .confirmationDialog(confirmationTitle, isPresented: $confirmApply, titleVisibility: .visible) {
            Button("Apply Changes") { Task { await store.apply() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This changes the achievements on your Steam account.")
        }
        .alert("Done", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.notice ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(gameName).font(.title2.bold())
                Text("\(store.unlockedCount) of \(store.achievements.count) unlocked")
                    .foregroundStyle(.secondary)
                if !store.statsConfirmed {
                    Text("Steam didn't confirm this game's stats, so changes might not be accepted.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            TextField("Search", text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 180)
                .accessibilityLabel("Search achievements")
            Picker("Show", selection: $filter) {
                ForEach(AchievementFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
            .accessibilityLabel("Filter achievements")
        }
        .padding(12)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Unlock All Shown") { store.setWanted(true, for: visible) }
                .disabled(visible.isEmpty || store.isBusy)
            Button("Lock All Shown") { store.setWanted(false, for: visible) }
                .disabled(visible.isEmpty || store.isBusy)
            Button("Revert") { store.revert() }
                .disabled(store.pendingCount == 0 || store.isBusy)

            Spacer()

            if store.isBusy { ProgressView().controlSize(.small) }
            Button(store.pendingCount == 0 ? "Apply Changes" : "Apply \(store.pendingCount) Change\(store.pendingCount == 1 ? "" : "s")") {
                confirmApply = true
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(store.pendingCount == 0 || store.isBusy)
        }
        .padding(12)
    }

    private var confirmationTitle: String {
        let plan = store.plannedChanges
        var parts: [String] = []
        if plan.unlock > 0 { parts.append("unlock \(plan.unlock)") }
        if plan.lock > 0 { parts.append("lock \(plan.lock)") }
        return "Apply changes to \(gameName)? This will \(parts.joined(separator: " and ")) achievement\(plan.unlock + plan.lock == 1 ? "" : "s")."
    }
}

private struct AchievementRow: View {
    let achievement: Achievement
    let icon: NSImage?
    @Binding var isOn: Bool
    let isPending: Bool

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "trophy").foregroundStyle(.secondary).padding(10)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .opacity(isOn ? 1 : 0.6)

            VStack(alignment: .leading, spacing: 2) {
                Text(achievement.title).font(.headline)
                if achievement.detail.isEmpty {
                    Text(achievement.hidden ? "Hidden achievement" : "No description")
                        .font(.subheadline).italic().foregroundStyle(.secondary)
                } else {
                    Text(achievement.detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                if isPending {
                    Text(isOn ? "Will unlock" : "Will lock")
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                } else if let date = achievement.unlockDate {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle("Unlocked", isOn: $isOn)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel("\(achievement.title) unlocked")
        }
        .padding(.vertical, 4)
    }
}
