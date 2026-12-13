// Updates from GitHub releases. A download is only installed if it carries the release pipeline's signature.
import AppKit
import CryptoKit

final class Updater: ObservableObject {
    static let repository = "cmxau/vinyl-for-mac"
    /// The other half is the pipeline's UPDATE_KEY secret.
    static let publicKey = "vsVDwGD7nlsuyKh/cYwiWp8EMd1IyxU9PqfEfivJMZI="

    struct Release {
        let version: String
        let dmg, signature: URL
    }
    enum Failure: LocalizedError {
        case unsigned, wrongApp, notInstalled, tool(String)
        var errorDescription: String? {
            switch self {
            case .unsigned: return "The download is not signed by Vinyl's release key."
            case .wrongApp: return "The download is not a newer version of Vinyl."
            case .notInstalled: return "Move Vinyl to the Applications folder first."
            case .tool(let name): return "\(name) failed."
            }
        }
    }

    @Published var status = "Updates"
    @Published var available: Release?
    @Published var busy = false

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    static func newer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

    static func verify(_ data: Data, signature: Data, key: String) -> Bool {
        guard let raw = Data(base64Encoded: key),
            let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
            let text = String(data: signature, encoding: .utf8),
            let signature = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return false }
        return key.isValidSignature(signature, for: data)
    }

    /// Writes `file.sig`, with the private key taken from the environment.
    static func sign(_ file: URL) throws {
        guard let text = ProcessInfo.processInfo.environment["UPDATE_KEY"],
            let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines))
        else { throw Failure.unsigned }
        let signature = try Curve25519.Signing.PrivateKey(rawRepresentation: raw).signature(for: Data(contentsOf: file))
        try Data(signature.base64EncodedString().utf8).write(to: file.appendingPathExtension("sig"))
    }

    static func selftest() {
        precondition(newer("1.10.0", than: "1.9.1") && !newer("1.1.0", than: "1.1.0"))
        let key = Curve25519.Signing.PrivateKey(), data = Data("vinyl".utf8)
        let signature = Data(try! key.signature(for: data).base64EncodedString().utf8)
        let mine = key.publicKey.rawRepresentation.base64EncodedString()
        precondition(verify(data, signature: signature, key: mine))
        precondition(!verify(Data("other".utf8), signature: signature, key: mine))
        precondition(!verify(data, signature: signature, key: publicKey), "another key's signature is refused")
    }

    /// Once a day, and at launch, if the user asked for automatic updates.
    func start() {
        let automatic = { [weak self] in
            if Settings.autoUpdate { self?.check() }
        }
        Timer.scheduledTimer(withTimeInterval: 86400, repeats: true) { _ in automatic() }
        automatic()
    }

    func check() {
        guard !busy else { return }
        busy = true
        status = "Checking…"
        Task { @MainActor in
            defer { busy = false }
            do {
                guard let release = try await latest(), Self.newer(release.version, than: Self.currentVersion) else {
                    status = "Vinyl is up to date"
                    available = nil
                    return
                }
                status = "Version \(release.version) is available"
                available = release
                if Settings.autoUpdate { try await download(release) }
            } catch {
                status = error.localizedDescription
            }
        }
    }

    func install(_ release: Release) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { try await download(release) } catch { status = error.localizedDescription }
        }
    }

    /// Nil when nothing has been released yet.
    private func latest() async throws -> Release? {
        struct Reply: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: URL
            }
            let tag_name: String
            let assets: [Asset]
        }
        let url = URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!
        let (data, response) = try await URLSession.shared.data(from: url)
        if (response as? HTTPURLResponse)?.statusCode == 404 { return nil }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        func asset(_ name: String) -> URL? { reply.assets.first { $0.name == name }?.browser_download_url }
        guard let dmg = asset("Vinyl.dmg"), let signature = asset("Vinyl.dmg.sig") else { return nil }
        let tag = reply.tag_name
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, dmg: dmg, signature: signature)
    }

    @MainActor private func download(_ release: Release) async throws {
        status = "Downloading \(release.version)…"
        let (signature, _) = try await URLSession.shared.data(from: release.signature)
        let (dmg, _) = try await URLSession.shared.data(from: release.dmg)
        guard Self.verify(dmg, signature: signature, key: Self.publicKey) else { throw Failure.unsigned }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Vinyl-update.dmg")
        try dmg.write(to: file, options: .atomic)
        defer { try? FileManager.default.removeItem(at: file) }
        let app = Bundle.main.bundleURL
        try Self.replace(app, with: file, newerThan: Self.currentVersion)
        // A helper waits for this copy to quit, then opens the new one.
        try Process.run(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: [
                "-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$2\"", "sh",
                String(ProcessInfo.processInfo.processIdentifier), app.path,
            ])
        NSApp.terminate(nil)
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let p = try Process.run(URL(fileURLWithPath: tool), arguments: arguments)
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw Failure.tool((tool as NSString).lastPathComponent) }
    }

    /// Puts the app inside `dmg` where `app` is.
    static func replace(_ app: URL, with dmg: URL, newerThan version: String) throws {
        let files = FileManager.default
        guard !app.path.contains("/AppTranslocation/"),
            files.isWritableFile(atPath: app.deletingLastPathComponent().path)
        else { throw Failure.notInstalled }
        let mount = files.temporaryDirectory.appendingPathComponent("vinyl-\(UUID().uuidString)")
        try files.createDirectory(at: mount, withIntermediateDirectories: true)
        try run(
            "/usr/bin/hdiutil",
            ["attach", "-quiet", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path])
        defer { try? run("/usr/bin/hdiutil", ["detach", "-quiet", mount.path]) }
        let new = mount.appendingPathComponent("Vinyl.app")
        // An old release is signed too, so the version inside is what counts.
        let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == "local.vinyl",
            let found = info?["CFBundleShortVersionString"] as? String, newer(found, than: version)
        else { throw Failure.wrongApp }
        let holding = try files.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: holding) }
        let staged = holding.appendingPathComponent("Vinyl.app")
        try files.copyItem(at: new, to: staged)
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.path])
        _ = try files.replaceItemAt(app, withItemAt: staged)
    }
}
