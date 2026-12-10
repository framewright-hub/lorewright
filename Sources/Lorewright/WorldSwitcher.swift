import SwiftUI
import AppKit
import LorewrightCore

// The open world at the top of the sidebar; a click shows the other worlds in a popover, without leaving the screen.

extension AppModel {
    /// Saves everything in the open world, then opens another one in the same window and section.
    func switchWorld(to url: URL) {
        guard url.standardizedFileURL != store?.url.standardizedFileURL else { return }
        let keep = section
        close()
        open(url)
        if store != nil { section = isVisible(keep) ? keep : .manuscript }
    }
}

struct WorldsSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Universum").font(.system(size: 11, weight: .semibold)).foregroundStyle(LW.text3).padding(.horizontal, 18)
            Button { model.showWorlds.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "globe.europe.africa").foregroundStyle(LW.accent).frame(width: 18)
                    Text(model.world.name).foregroundStyle(LW.text).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(LW.text3)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(model.showWorlds ? LW.accentBg : LW.card.opacity(0.6)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .help("Switch to another world in your Universum")
            .accessibilityLabel("World: \(model.world.name). Switch world")
            .popover(isPresented: $model.showWorlds, arrowEdge: .trailing) { WorldsPopover(close: { model.showWorlds = false }) }
        }
        .padding(.bottom, 6)
    }
}

struct WorldsPopover: View {
    @EnvironmentObject var model: AppModel
    var close: () -> Void

    struct Item: Identifiable { var url: URL; var name: String; var detail: String; var id: String { url.path } }

    var items: [Item] {
        Recents.urls.map { u in
            let w = try? ProjectStore(url: u).loadWorld()
            let folder = u.deletingPathExtension().lastPathComponent
            let scenes = (try? FileManager.default.contentsOfDirectory(atPath: u.appendingPathComponent("manuscript").path))?.filter { $0.hasSuffix(".md") }.count ?? 0
            let maps = w?.maps.count ?? 0
            var detail = "\(scenes) scene\(scenes == 1 ? "" : "s")"
            if maps > 0 { detail += ", \(maps) map\(maps == 1 ? "" : "s")" }
            if let w, w.name != folder { detail = "\(folder) · " + detail }
            return Item(url: u, name: w?.name ?? folder, detail: detail)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Universum").font(.headline).padding(.horizontal, 8).padding(.bottom, 2)
            ForEach(items) { it in
                let current = it.url.standardizedFileURL == model.store?.url.standardizedFileURL
                Button {
                    close()
                    if !current { DispatchQueue.main.async { model.switchWorld(to: it.url) } }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: current ? "checkmark.circle.fill" : "globe.europe.africa")
                            .foregroundStyle(current ? LW.accent : LW.text2).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(it.name).font(.callout.weight(current ? .semibold : .regular)).foregroundStyle(LW.text)
                            Text(it.detail).font(.caption).foregroundStyle(LW.text3)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7).fill(current ? LW.accentBg : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider().padding(.vertical, 4)
            Button { close(); DispatchQueue.main.async { model.openPanel() } } label: { Label("Open a World…", systemImage: "folder") }
                .buttonStyle(.plain).padding(.horizontal, 8).padding(.vertical, 3)
            Button { close(); DispatchQueue.main.async { model.showNewWorld = true } } label: { Label("Start a New World…", systemImage: "square.and.pencil") }
                .buttonStyle(.plain).padding(.horizontal, 8).padding(.vertical, 3)
        }
        .padding(10)
        .frame(width: 290)
    }
}
