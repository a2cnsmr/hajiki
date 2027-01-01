import MadoriCore
import MadoriEngine
import SwiftUI

/// 保存済みの間取りの、名前の変更と削除（madori の SPEC 5.9）
struct LayoutsView: View {
    @ObservedObject var store: LayoutStore
    let currentKey: () -> String
    @State private var selection: UUID?

    var body: some View {
        NavigationSplitView {
            List(store.layouts, selection: $selection) { layout in
                VStack(alignment: .leading) {
                    Text(layout.displayName)
                    Text(ConfigurationKey.describe(layout.configurationKey)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            if let layout = store.layouts.first(where: { $0.id == selection }) {
                LayoutDetail(store: store, layout: layout).id(layout.id)
            } else {
                Text(store.layouts.isEmpty ? "保存済みの間取りはまだありません" : "間取りを選んでください").foregroundStyle(.secondary)
            }
        }
        .onAppear { selection = (store.layout(forKey: currentKey()) ?? store.layouts.first)?.id }
    }
}

private struct LayoutDetail: View {
    let store: LayoutStore
    let layout: MadoriCore.Layout
    @State private var name: String
    @State private var asksToDelete = false

    init(store: LayoutStore, layout: MadoriCore.Layout) {
        self.store = store
        self.layout = layout
        _name = State(initialValue: layout.name ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("名前（例: 自宅、オフィス）", text: $name).onSubmit(rename)
                Button("名前を保存", action: rename)
                Spacer()
                Button("この間取りを削除…", role: .destructive) { asksToDelete = true }
            }
            Text("保存: \(layout.storedAt.formatted(date: .abbreviated, time: .shortened))　\(layout.windows.count) 枚")
                .font(.caption).foregroundStyle(.secondary)
            List {
                ForEach(layout.displays, id: \.index) { display in
                    Section("\(display.kind == .builtin ? "内蔵" : "外部") \(Int(display.size.width))×\(Int(display.size.height))（\(display.reference.name)）") {
                        ForEach(windows(on: display.index), content: row)
                    }
                }
            }
        }
        .padding()
        .confirmationDialog("「\(layout.displayName)」を削除しますか？", isPresented: $asksToDelete) {
            Button("削除", role: .destructive) { store.delete(layoutID: layout.id) }
        }
    }

    private func windows(on display: Int) -> [StoredWindow] {
        layout.windows.filter { $0.display == display }.sorted { ($0.space?.index ?? 0) < ($1.space?.index ?? 0) }
    }

    private func row(_ window: StoredWindow) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(window.appName + (window.title.map { "「\($0)」" } ?? "")).lineLimit(1)
                Text((window.space.map { "Space \($0.index)" } ?? "Space の記録なし")
                    + "　x \(Int(window.frame.x))　y \(Int(window.frame.y))　\(Int(window.frame.width))×\(Int(window.frame.height))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("削除") { store.delete(windowID: window.id, in: layout.id) }
        }
    }

    private func rename() { store.rename(layoutID: layout.id, to: name) }
}
