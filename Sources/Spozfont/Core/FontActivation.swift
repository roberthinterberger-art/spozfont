import Foundation
import CoreText

/// Aktivieren/Deaktivieren über CoreText – die Dateien bleiben, wo sie sind.
/// Bereich `.user`: für alle Programme sichtbar und über Neustarts hinweg aktiv.
enum FontActivation {
    static func isActive(path: String) -> Bool {
        CTFontManagerGetScopeForURL(URL(fileURLWithPath: path) as CFURL) != .none
    }

    /// Gibt Fehlermeldungen zurück (leer = alles gut).
    static func activate(paths: [String]) async -> [String] {
        await run(paths: paths, register: true)
    }

    static func deactivate(paths: [String]) async -> [String] {
        await run(paths: paths, register: false)
    }

    private static func run(paths: [String], register: Bool) async -> [String] {
        guard !paths.isEmpty else { return [] }
        let urls = paths.map { URL(fileURLWithPath: $0) } as CFArray
        return await withCheckedContinuation { (cont: CheckedContinuation<[String], Never>) in
            let box = ErrorBox()
            let handler: (CFArray, Bool) -> Bool = { errors, done in
                for case let e as NSError in (errors as [AnyObject]) {
                    // „schon registriert“ bzw. „nicht registriert“ sind beim Umschalten kein echtes Problem
                    let code = CTFontManagerError(rawValue: CFIndex(e.code))
                    if code == .alreadyRegistered || code == .notRegistered { continue }
                    let file = (e.userInfo[kCTFontManagerErrorFontURLsKey as String] as? [URL])?.first?.lastPathComponent ?? ""
                    box.add("\(file): \(e.localizedDescription)")
                }
                if done { cont.resume(returning: box.messages) }
                return true
            }
            if register {
                CTFontManagerRegisterFontURLs(urls, .user, true, handler)
            } else {
                CTFontManagerUnregisterFontURLs(urls, .user, handler)
            }
        }
    }

    private final class ErrorBox: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        func add(_ s: String) { lock.lock(); list.append(s); lock.unlock() }
        var messages: [String] { lock.lock(); defer { lock.unlock() }; return list }
    }
}
