import AppKit

/// The live scene on the lock screen.
///
/// macOS has no public way to do this. A window moved into a SkyLight space with a high absolute level is drawn
/// over the lock screen. These are private calls, so a macOS update can break them; `available` is then false.
/// Only a middle band of the screen is covered, which leaves the clock and the password field alone.
final class LockScreen {
    static var screenIsLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SetLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias Move = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

    private var window: NSWindow?
    private var connection: Int32 = 0
    private var space: Int32 = 0
    private var move: Move?
    var showing: Bool { window?.isVisible ?? false }
    var available: Bool { move != nil }

    init() {
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        guard let library = dlopen(path, RTLD_NOW),
            let main = dlsym(library, "SLSMainConnectionID"),
            let create = dlsym(library, "SLSSpaceCreate"),
            let level = dlsym(library, "SLSSpaceSetAbsoluteLevel"),
            let show = dlsym(library, "SLSShowSpaces"),
            let add = dlsym(library, "SLSSpaceAddWindowsAndRemoveFromSpaces")
        else { return }
        connection = unsafeBitCast(main, to: Connection.self)()
        space = unsafeBitCast(create, to: Create.self)(connection, 1, 0)
        guard space != 0, unsafeBitCast(level, to: SetLevel.self)(connection, space, 400) == 0 else { return }
        _ = unsafeBitCast(show, to: Show.self)(connection, [space] as CFArray)  // its result means nothing
        move = unsafeBitCast(add, to: Move.self)
    }

    /// Puts `view`, which fills `screen`, over the lock screen.
    func show(_ view: NSView, on screen: NSScreen) {
        guard let move else { return }
        let size = screen.frame.size
        let bottom = (size.height * 0.18).rounded()
        let band = NSRect(
            x: screen.frame.minX, y: screen.frame.minY + bottom, width: size.width,
            height: (size.height * 0.57).rounded())
        let w = window ?? NSWindow(contentRect: band, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.ignoresMouseEvents = true
        w.hasShadow = false
        w.backgroundColor = .clear
        w.isOpaque = false
        w.canBecomeVisibleWithoutLogin = true
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        w.setFrame(band, display: false)
        window = w
        w.contentView!.addSubview(view)
        view.frame = NSRect(x: 0, y: -bottom, width: size.width, height: size.height)
        view.layer?.contentsScale = screen.backingScaleFactor
        w.orderFrontRegardless()
        _ = move(connection, space, [w.windowNumber] as CFArray, 7)
    }

    func hide() { window?.orderOut(nil) }
}
