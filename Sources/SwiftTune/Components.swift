import SwiftUI
import AppKit
import SwiftTuneCore

struct IconButton: View {
    var symbol: String
    var help: String
    var active = false
    var size: CGFloat = 28
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .frame(width: max(24, size), height: max(24, size)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}
struct Pill: View {
    var text: String
    var color: Color = .secondary
    var body: some View {
        Text(text).font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(color).padding(.horizontal, 7).padding(.vertical, 4)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
    }
}
@MainActor private enum ImageCache {
    static let cache = NSCache<NSString, NSImage>()
    static func image(_ path: String) -> NSImage? {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        cache.setObject(image, forKey: path as NSString); return image
    }
}
struct ArtworkView: View {
    var track: Track?
    var size: CGFloat = 40
    var body: some View {
        Group {
            if let path = track?.metadata.artworkPath, let image = ImageCache.image(path) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [.indigo.opacity(0.8), .purple.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "waveform").font(.system(size: size * 0.34, weight: .light)).foregroundStyle(.white.opacity(0.85))
                }
            }
        }.frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: max(5, size * 0.10)))
    }
}
struct VideoArtwork: View {
    var url: URL?
    var width: CGFloat = 136
    var height: CGFloat = 92
    var body: some View {
        AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: {
            ZStack { Color.indigo.opacity(0.13); Image(systemName: "waveform.path").font(.system(size: 32)).foregroundStyle(.indigo) }
        }.frame(width: width, height: height).clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.055)))
    }
}
struct BinaryStatus: View {
    var name: String
    var override = ""
    var compact = false
    var body: some View {
        let path = BinaryLocator.locate(name, override: override)
        HStack(spacing: 5) {
            Circle().fill(path == nil ? Color.orange : .green).frame(width: 6, height: 6)
            Text(compact ? name : (path?.path ?? "\(name) · 未安装")).font(.system(size: 11, design: .monospaced)).lineLimit(1)
        }.foregroundStyle(.secondary).help(path?.path ?? "在设置中配置 \(name)")
    }
}
