// The words of a song, and the sheet they are written on in the Lyrics scene.
import AppKit

struct Lyrics {
    /// `time` is when the line is sung, in seconds. Nil throughout when the words come without timing.
    var lines: [(time: Double?, text: String)]
    var synced: Bool { lines.first?.time != nil }

    /// More lines than any song has; past this the rest is ignored.
    private static let longest = 1000

    /// Untimed words, one line of text per line.
    init?(plain: String) {
        lines = plain.split(whereSeparator: \.isNewline).prefix(Self.longest).map {
            (nil, String($0.trimmingCharacters(in: .whitespaces).prefix(300)))
        }
        if lines.isEmpty { return nil }
    }

    /// The LRC format: "[01:23.45] words", with one or more time tags to a line.
    init?(lrc: String) {
        var timed: [(time: Double?, text: String)] = []
        for line in lrc.split(whereSeparator: \.isNewline).prefix(Self.longest) {
            var rest = Substring(line)
            var times: [Double] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let parts = rest[rest.index(after: rest.startIndex)..<end].split(separator: ":")
                if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]),
                    (0..<86_400).contains(m * 60 + s)
                {
                    times.append(m * 60 + s)
                }
                rest = rest[rest.index(after: end)...]
            }
            let text = String(rest.trimmingCharacters(in: .whitespaces).prefix(300))
            timed += times.map { ($0, text.isEmpty ? "♪" : text) }
        }
        if timed.isEmpty { return nil }
        lines = timed.sorted { $0.time! < $1.time! }
    }

    /// The line being sung at `position` seconds; -1 before the first. Timed words only.
    func line(at position: Double) -> Int { (lines.lastIndex { $0.time! <= position }) ?? -1 }

    /// The square sheet that stands in the holder. Shows `lines` from just above `current`, which is picked out;
    /// without a current line, from `first`. With no lyrics, `message`.
    static func sheet(title: String, artist: String, _ lyrics: Lyrics?, current: Int?, first: Int, message: String)
        -> CGImage
    {
        let size = 1024.0, margin = 76.0
        let ctx = CGContext(
            data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.91, green: 0.87, blue: 0.80, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        ctx.translateBy(x: 0, y: size)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

        let ink = NSColor(srgbRed: 0.13, green: 0.10, blue: 0.08, alpha: 1)
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        centred.lineBreakMode = .byWordWrapping
        /// Draws `text` from `y` down and returns where it ends, or nil if it would not fit above `limit`.
        func write(_ text: String, _ y: Double, _ font: NSFont, _ alpha: Double, limit: Double = size - margin)
            -> Double?
        {
            let styled = NSAttributedString(
                string: text,
                attributes: [
                    .font: font, .foregroundColor: ink.withAlphaComponent(alpha), .paragraphStyle: centred,
                ])
            let width = size - 2 * margin
            let height = styled.boundingRect(
                with: NSSize(width: width, height: size), options: .usesLineFragmentOrigin
            ).height.rounded(.up)
            guard y + height <= limit else { return nil }
            styled.draw(with: NSRect(x: margin, y: y, width: width, height: height), options: .usesLineFragmentOrigin)
            return y + height
        }
        var y = write(title, 56, .systemFont(ofSize: 40, weight: .semibold), 0.9, limit: 200) ?? 100
        y = write(artist, y + 4, .systemFont(ofSize: 32), 0.6, limit: 260) ?? y
        ctx.setFillColor(ink.withAlphaComponent(0.2).cgColor)
        ctx.fill(CGRect(x: size / 2 - 60, y: y + 24, width: 120, height: 3))
        y += 60
        guard let lyrics else {
            _ = write(message, 500, .systemFont(ofSize: 44, weight: .medium), 0.55)
            return ctx.makeImage()!
        }
        var i = current.map { max($0 - 2, 0) } ?? first
        while i < lyrics.lines.count {
            let now = i == current
            let font = NSFont.systemFont(ofSize: now ? 54 : 46, weight: now ? .bold : .regular)
            guard let below = write(lyrics.lines[i].text, y, font, now ? 1 : current == nil ? 0.8 : 0.45) else { break }
            y = below + 22
            i += 1
        }
        return ctx.makeImage()!
    }
}
