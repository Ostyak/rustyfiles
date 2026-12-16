import Foundation
import CoreServices

// --- Порт на macOS 10.15 (Catalina) ---
//
// UTType/UniformTypeIdentifiers — API macOS 11+. На 10.15 используется старый
// CoreServices-API (те же строковые идентификаторы: "public.folder", "public.movie",
// "com.apple.package"…). Покрытие — ровно то, что использует приложение:
// identifier, init(_:), init?(filenameExtension:), константы, conforms(to:).
struct UTType: Equatable, Hashable {
    let identifier: String

    init(_ identifier: String) {
        self.identifier = identifier
    }

    init?(filenameExtension ext: String) {
        guard !ext.isEmpty,
              let cf = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, ext as CFString, nil)?.takeRetainedValue() as String?,
              !cf.isEmpty
        else { return nil }
        self.identifier = cf
    }

    static var folder: UTType { UTType("public.folder") }
    static var data: UTType { UTType("public.data") }
    static var movie: UTType { UTType("public.movie") }
    static var image: UTType { UTType("public.image") }
    static var package: UTType { UTType("com.apple.package") }
    static var application: UTType { UTType("com.apple.application-bundle") }
    static var bundle: UTType { UTType("com.apple.bundle") }

    func conforms(to other: UTType) -> Bool {
        UTTypeConformsTo(identifier as CFString, other.identifier as CFString)
    }
}

// NSWorkspace.urlsForApplications(toOpen:) — в SDK 11.1 отсутствует (это API более
// новых систем); старый эквивалент — LSCopyApplicationURLsForURL (10.3+).
// kLSRolesAll (0xFFFFFFFF) из LSInfo.h не попал в модульный импорт — задаём локально.
private let allRolesMask = LSRolesMask(rawValue: 0xFFFFFFFF)

func applicationsForOpening(_ url: URL) -> [URL] {
    guard let cf = LSCopyApplicationURLsForURL(url as CFURL, allRolesMask) else { return [] }
    let arr = cf.takeRetainedValue() as NSArray
    return (arr as? [URL]) ?? []
}

// NSWorkspace.setDefaultApplication(at:toOpen:) — API более новых систем; старый
// эквивалент — LSSetDefaultRoleHandlerForContentType (10.4+). Возвращает ошибку, если есть.
func setDefaultApp(_ appURL: URL, forType typeID: String) -> Error? {
    guard let bundleID = Bundle(url: appURL)?.bundleIdentifier else {
        return NSError(domain: NSCocoaErrorDomain, code: 3010,
                      userInfo: [NSLocalizedDescriptionKey: String(localized: "The app has no bundle identifier")])
    }
    let status = LSSetDefaultRoleHandlerForContentType(typeID as CFString, allRolesMask, bundleID as CFString)
    return status == noErr ? nil : NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: nil)
}