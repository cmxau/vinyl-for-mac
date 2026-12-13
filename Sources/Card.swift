import AppKit

/// Track, artist and progress, set straight onto the scene: no box. White on dark surroundings, dark on light
/// ones, each with a soft glow of the other shade.
final class Card: NSView {
    let title = NSTextField(labelWithString: ""), artist = NSTextField(labelWithString: "")
    private let track = CALayer(), fill = CALayer()
    var progress = 0.0 {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fill.frame.size.width = track.bounds.width * progress
            CATransaction.commit()
        }
    }
    /// Whether what lies behind is light.
    var onLight = false { didSet { paint() } }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: 74))
        wantsLayer = true
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        artist.font = .systemFont(ofSize: 12, weight: .medium)
        for (v, y, h) in [(title, 36, 20), (artist, 18, 17)] as [(NSTextField, CGFloat, CGFloat)] {
            v.frame = NSRect(x: 8, y: y, width: 304, height: h)
            v.alignment = .center
            v.lineBreakMode = .byTruncatingTail
            addSubview(v)
        }
        track.frame = CGRect(x: 80, y: 8, width: 160, height: 3)
        track.cornerRadius = 1.5
        track.shadowOpacity = 0.5
        track.shadowRadius = 4
        track.shadowOffset = CGSize(width: 0, height: -1)
        fill.frame = CGRect(x: 0, y: 0, width: 0, height: 3)
        fill.cornerRadius = 1.5
        track.addSublayer(fill)
        layer?.addSublayer(track)
        paint()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func paint() {
        let ink: NSColor = onLight ? .black : .white, halo: NSColor = onLight ? .white : .black
        let shadow = NSShadow()
        shadow.shadowColor = halo.withAlphaComponent(0.75)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        title.textColor = ink.withAlphaComponent(onLight ? 0.88 : 1)
        artist.textColor = ink.withAlphaComponent(onLight ? 0.7 : 0.82)
        (title.shadow, artist.shadow) = (shadow, shadow)
        track.shadowColor = halo.cgColor
        track.backgroundColor = ink.withAlphaComponent(0.25).cgColor
        fill.backgroundColor = ink.withAlphaComponent(onLight ? 0.75 : 0.9).cgColor
    }
}
