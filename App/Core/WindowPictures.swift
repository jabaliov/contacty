#if DEBUG
import AppKit

/// Debug builds with sample data only: `--snapshot FOLDER` writes a picture of every open window, then quits.
/// It lets the interface be checked and documented without access to the screen.
@MainActor enum WindowPictures {
    static func run() async {
        guard Launch.demo, let folder = Launch.value("--snapshot") else { return }
        NSApp.activate()
        for window in NSApp.windows { window.orderFrontRegardless() }
        try? await Task.sleep(for: .seconds(Double(Launch.value("--wait") ?? "") ?? 2.5))
        for (i, window) in NSApp.windows.enumerated() {
            for (j, w) in ([window] + window.sheets).enumerated() {
                guard let view = w.contentView?.superview, view.bounds.width > 100, let image = draw(view, in: w) else { continue }
                let file = URL(filePath: folder).appending(path: "\(Launch.value("--name") ?? "window")-\(i)-\(j).png")
                do { try image.representation(using: .png, properties: [:])?.write(to: file) } catch { print("snapshot:", error) }
            }
        }
        NSApp.terminate(nil)
    }

    /// Glass and vibrancy are drawn by the window server, so they are replaced by plain shapes here.
    private static func draw(_ view: NSView, in window: NSWindow) -> NSBitmapImageRep? {
        guard let image = bitmap(view.bounds.size), let context = NSGraphicsContext(bitmapImageRep: image) else { return nil }
        let all = descendants(of: view)
        let glass = all.compactMap { $0 as? NSGlassEffectView }.filter { !$0.isHiddenOrHasHiddenAncestor }
        let selections = all.filter { $0 is NSVisualEffectView && $0.superview is NSTableRowView && !$0.isHiddenOrHasHiddenAncestor }
        for v in glass as [NSView] + selections { v.isHidden = true }
        guard let base = picture(view) else { return nil }
        for v in glass as [NSView] + selections { v.isHidden = false }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let shape = NSBezierPath(roundedRect: view.bounds, xRadius: 16, yRadius: 16)
            shape.addClip()
            if CommandLine.arguments.contains("--tree") { print(view.perform(Selector(("_subtreeDescription")))?.takeUnretainedValue() ?? "") }
            NSColor.windowBackgroundColor.setFill(); view.bounds.fill()
            func frame(_ v: NSView) -> NSRect {
                var r = v.convert(v.bounds, to: view)
                if view.isFlipped { r.origin.y = view.bounds.height - r.maxY }
                return r
            }
            func select(in parent: NSView?) {
                for v in selections where parent.map({ v.isDescendant(of: $0) }) ?? !glass.contains(where: { v.isDescendant(of: $0) }) {
                    NSColor.labelColor.withAlphaComponent(0.11).setFill()
                    NSBezierPath(roundedRect: frame(v), xRadius: 9, yRadius: 9).fill()
                }
            }
            base.draw(in: view.bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            select(in: nil)
            for g in glass {
                let r = frame(g), side = r.height > 200
                let path = side ? NSBezierPath(rect: r) : NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
                (side ? NSColor.underPageBackgroundColor.withAlphaComponent(0.12) : NSColor.controlBackgroundColor).setFill(); path.fill()
                if !side { NSColor.separatorColor.setStroke(); path.lineWidth = 1; path.stroke() }
                select(in: g)
                guard let content = g.contentView, let p = picture(content) else { continue }
                if !side, r.width < 40, isBlank(p), let symbol = NSImage(systemSymbolName: "sidebar.leading", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 15, weight: .regular).applying(.init(paletteColors: [.secondaryLabelColor]))) {
                    symbol.draw(in: NSRect(x: r.midX - symbol.size.width / 2, y: r.midY - symbol.size.height / 2, width: symbol.size.width, height: symbol.size.height))
                }
                p.draw(in: frame(content), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
                for row in descendants(of: g).compactMap({ $0 as? NSTableRowView }) where side {
                    for cell in row.subviews where !(cell is NSVisualEffectView) {
                        picture(cell)?.draw(in: frame(cell), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
                    }
                }
            }
            for (kind, color) in [(NSWindow.ButtonType.closeButton, NSColor.systemRed), (.miniaturizeButton, .systemYellow), (.zoomButton, .systemGreen)] {
                guard let b = window.standardWindowButton(kind), !b.isHidden else { continue }
                color.setFill(); NSBezierPath(ovalIn: frame(b)).fill()
            }
        }
        return image
    }

    /// The sidebar button is drawn by the window server too.
    private static func isBlank(_ image: NSBitmapImageRep) -> Bool {
        for x in stride(from: 0, to: image.pixelsWide, by: 3) {
            for y in stride(from: 0, to: image.pixelsHigh, by: 3) {
                if let c = image.colorAt(x: x, y: y), c.alphaComponent > 0.1, c.brightnessComponent < 0.9 { return false }
            }
        }
        return true
    }
    private static func picture(_ view: NSView) -> NSBitmapImageRep? {
        guard let image = bitmap(view.bounds.size) else { return nil }
        view.cacheDisplay(in: view.bounds, to: image)
        return image
    }
    private static func bitmap(_ size: NSSize) -> NSBitmapImageRep? {
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        image?.size = size
        return image
    }
    private static func descendants(of view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants(of: $0) } }
}
#endif
