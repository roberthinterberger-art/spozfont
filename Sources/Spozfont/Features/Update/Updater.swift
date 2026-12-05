import AppKit
import Security

/// Eine Version auf GitHub (Releases).
struct UpdateRelease: Equatable, Sendable {
    let version: String
    let title: String
    let notes: String
    let page: URL
    /// Download der fertigen App (`Spozfont.zip`), falls im Release vorhanden
    let zip: URL?
}

/// Sucht auf GitHub nach neuen Versionen und tauscht die App auf Wunsch selbst aus.
///
/// Sicherheit: Die geladene App wird nur eingesetzt, wenn sie mit DEMSELBEN Zertifikat signiert ist
/// wie die laufende (Designated Requirement der laufenden App). So kann ein untergeschobenes Release
/// nichts ausrichten, und macOS-Erlaubnisse bleiben erhalten. Diese Prüfung nie entfernen.
/// Die alte App kommt in den Papierkorb, nicht weg.
@MainActor @Observable
final class Updater {
    static let shared = Updater()

    static let enabledKey = "checkForUpdates"
    /// Version der laufenden App (Info.plist).
    nonisolated static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
    private static let lastCheckKey = "lastUpdateCheck"
    private static let skippedKey = "skippedUpdateVersion"
    private static let repo = "roberthinterberger-art/spozfont"
    static var releasesPage: URL { URL(string: "https://github.com/\(repo)/releases")! }

    enum Phase: Equatable {
        case idle, checking, upToDate
        case available(UpdateRelease)
        case working(String)
        case failed(String, UpdateRelease?)
    }
    var phase: Phase = .idle {
        didSet {
            switch phase {
            case .working(let t): NSLog("Spozfont-Update: %@", t)
            case .failed(let m, _): NSLog("Spozfont-Update FEHLER: %@", m)
            case .available(let r): NSLog("Spozfont-Update: Version %@ verfügbar", r.version)
            default: break
            }
        }
    }

    /// Testhilfe: `SPOZFONT_UPDATE_AUTOINSTALL=1` prüft sofort (ohne Tages-Sperre) und installiert ohne Rückfrage.
    /// Die Signaturprüfung gilt trotzdem. Siehe AGENTS.md.
    nonisolated static var testAutoInstall: Bool {
        ProcessInfo.processInfo.environment["SPOZFONT_UPDATE_AUTOINSTALL"] == "1"
    }

    // MARK: Prüfen

    /// Beim Start: höchstens einmal am Tag, nur wenn eingeschaltet. Liefert true, wenn ein
    /// (nicht übersprungenes) Update da ist. Fehler bleiben still.
    func checkIfDue() async -> Bool {
        if Self.testAutoInstall {
            await check(manual: true)
            if case .available(let r) = phase { await install(r) }
            return true
        }
        let d = UserDefaults.standard
        let enabled = d.object(forKey: Self.enabledKey) as? Bool ?? true
        guard enabled else { return false }
        let last = d.double(forKey: Self.lastCheckKey)
        guard Date().timeIntervalSince1970 - last > 20 * 3600 else { return false }
        await check(manual: false)
        if case .available(let r) = phase, r.version != d.string(forKey: Self.skippedKey) { return true }
        if case .available = phase {} else { phase = .idle }
        return false
    }

    func check(manual: Bool) async {
        phase = .checking
        do {
            let r = try await Self.fetchLatest()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)
            phase = Self.isNewer(r.version, than: Self.currentVersion) ? .available(r) : .upToDate
        } catch {
            phase = manual ? .failed("Konnte nicht bei GitHub nachsehen: \(error.localizedDescription)", nil) : .idle
        }
    }

    func skip(_ r: UpdateRelease) {
        UserDefaults.standard.set(r.version, forKey: Self.skippedKey)
        phase = .idle
    }

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: URL
        let assets: [Asset]
    }

    private static func fetchLatest() async throws -> UpdateRelease {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!,
                             timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Spozfont/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession(configuration: .ephemeral).data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("GitHub antwortet nicht wie erwartet.") }
        let gh = try JSONDecoder().decode(GitHubRelease.self, from: data)
        let zip = gh.assets.first { $0.name == "Spozfont.zip" }?.browser_download_url
        let version = gh.tag_name.hasPrefix("v") ? String(gh.tag_name.dropFirst()) : gh.tag_name
        return UpdateRelease(version: version, title: gh.name ?? "Spozfont \(version)",
                             notes: (gh.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                             page: gh.html_url,
                             zip: zip.flatMap { $0.scheme == "https" && $0.host == "github.com" ? $0 : nil })
    }

    /// „1.10“ > „1.9“, „1.2.1“ > „1.2“
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        }
        let pa = parts(a), pb = parts(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: Selbst austauschen

    /// Grund, warum sich diese App nicht selbst austauschen kann – nil, wenn sie es kann.
    func selfInstallBlocker(for r: UpdateRelease) -> String? {
        let app = Bundle.main.bundleURL
        if r.zip == nil { return "Zu dieser Version gibt es keine fertige App zum Laden." }
        let project = app.deletingLastPathComponent().deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: project.appendingPathComponent("Package.swift").path) {
            return "Diese App ist selbst gebaut. Hol dir den neuen Stand mit git pull und baue sie mit scripts/build_app.sh neu."
        }
        if !FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) {
            return "Spozfont darf den Ordner „\(app.deletingLastPathComponent().lastPathComponent)“ nicht ändern."
        }
        return nil
    }

    func install(_ r: UpdateRelease) async {
        guard let zip = r.zip else { return }
        let fm = FileManager.default
        let current = Bundle.main.bundleURL
        do {
            phase = .working("Lade Spozfont \(r.version) …")
            // Arbeitsordner auf demselben Volume wie die App, damit das Verschieben klappt
            let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                  appropriateFor: current, create: true)
            defer { try? fm.removeItem(at: work) }   // nur eigene Zwischendateien
            let (tmp, resp) = try await URLSession(configuration: .ephemeral).download(from: zip)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("Download fehlgeschlagen.") }
            let zipFile = work.appendingPathComponent("Spozfont.zip")
            try fm.moveItem(at: tmp, to: zipFile)

            phase = .working("Packe aus und prüfe die Signatur …")
            let unpacked = work.appendingPathComponent("neu")
            try await Self.run("/usr/bin/ditto", ["-x", "-k", zipFile.path, unpacked.path])
            guard let newApp = Self.findApp(in: unpacked) else { throw UpdateError("In der Zip ist keine Spozfont-App.") }
            try Self.verify(newApp, expectedVersion: r.version)

            phase = .working("Tausche aus …")
            var trashed: NSURL?
            try fm.trashItem(at: current, resultingItemURL: &trashed)
            do {
                try fm.moveItem(at: newApp, to: current)
            } catch {
                if let t = trashed as URL? { try? fm.moveItem(at: t, to: current) }   // alte App zurück
                throw error
            }
            Self.relaunch(current)
        } catch {
            NSLog("Spozfont-Update: %@", String(describing: error))
            phase = .failed((error as? UpdateError)?.message ?? error.localizedDescription, r)
        }
    }

    private static func findApp(in dir: URL) -> URL? {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return nil }
        for case let u as URL in e {
            if u.pathExtension == "app" {
                if Bundle(url: u)?.bundleIdentifier == Bundle.main.bundleIdentifier { return u }
                e.skipDescendants()
            }
            if e.level > 3 { e.skipDescendants() }
        }
        return nil
    }

    /// Gleiche App, passende Version, gültig signiert mit demselben Zertifikat wie die laufende App.
    private static func verify(_ app: URL, expectedVersion: String) throws {
        let b = Bundle(url: app)
        let v = b?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        // Nie eine ältere oder gleiche Version einspielen. Genau gleich wie der Release-Name muss sie nicht sein.
        guard isNewer(v, than: Self.currentVersion) else {
            throw UpdateError("Die geladene App (Version \(v.isEmpty ? "?" : v)) ist nicht neuer als diese (\(Self.currentVersion)). Erwartet war \(expectedVersion).")
        }
        var me: SecCode?
        var requirement: SecRequirement?
        var newCode: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyDesignatedRequirement(me as! SecStaticCode, [], &requirement) == errSecSuccess,
              let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &newCode) == errSecSuccess, let newCode
        else { throw UpdateError("Die Signatur ließ sich nicht prüfen.") }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(newCode, flags, requirement) == errSecSuccess else {
            throw UpdateError("Die geladene App ist nicht mit demselben Zertifikat signiert wie diese. Aus Sicherheitsgründen wird sie nicht eingesetzt – bitte von Hand von der GitHub-Seite laden.")
        }
    }

    private static func run(_ tool: String, _ args: [String]) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            p.terminationHandler = { p in
                p.terminationStatus == 0 ? c.resume() : c.resume(throwing: UpdateError("Auspacken fehlgeschlagen."))
            }
            do { try p.run() } catch { c.resume(throwing: error) }
        }
    }

    /// Startet die neue App, sobald diese beendet ist. „open -n“, sonst holt macOS nur eine andere
    /// laufende Spozfont-Kopie nach vorn (gleiche Bundle-ID) statt die neue zu starten. Feste Befehlszeile, Pfad und Prozessnummer
    /// gehen als Argumente ($1, $2) hinein, nie in den Befehlstext.
    private static func relaunch(_ app: URL) {
        // Im Test (SPOZFONT_UPDATE_AUTOINSTALL) nicht neu starten: „open“ gibt die Test-Umgebung
        // (z. B. CFFIXED_USER_HOME) nicht weiter, die neue App liefe sonst mit den echten Daten.
        if testAutoInstall {
            NSLog("Spozfont-Update: Test – ausgetauscht, kein Neustart")
            AppDelegate.quitWithoutAsking = true
            NSApp.terminate(nil)
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open -n \"$2\"",
                       "spozfont-update", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try? p.run()
        AppDelegate.quitWithoutAsking = true   // sonst fragt Spozfont „Wirklich beenden?“
        NSApp.terminate(nil)
    }
}

struct UpdateError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

extension LibraryStore {
    /// Menü „Nach Updates suchen …“: Fenster sofort zeigen, Ergebnis erscheint darin.
    func checkForUpdates() {
        Updater.shared.phase = .checking
        sheet = .update
        Task { await Updater.shared.check(manual: true) }
    }

    /// Beim Start: nur melden, wenn wirklich eine neue Version da ist und nichts anderes offen ist.
    func checkForUpdatesIfDue() async {
        try? await Task.sleep(for: .seconds(3))
        if await Updater.shared.checkIfDue(), sheet == nil { sheet = .update }
    }
}
