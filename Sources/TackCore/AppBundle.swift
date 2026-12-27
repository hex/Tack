import Foundation

/// The bundle id of the app at the path `app`, which names the app's defaults, as its Info.plist gives it. Fails with
/// app-id-not-found, naming that file, when it cannot be read, is no property list or gives none.
public func bundleID(ofAppAt app: String) throws(TackError) -> String {
    let file = "\(app)/Contents/Info.plist"
    let contents: Data
    do throws(TackError) {
        contents = try readFile(file)
    } catch {
        guard case .io(_, _, let failure) = error else { throw error }
        throw .appIDNotFound(file: file, problem: String(cString: strerror(failure)))
    }
    guard let info = try? PropertyListSerialization.propertyList(from: contents, format: nil) else {
        throw .appIDNotFound(file: file, problem: "it is not a property list")
    }
    guard let id = (info as? [String: Any])?["CFBundleIdentifier"] as? String, !id.isEmpty else {
        throw .appIDNotFound(file: file, problem: "it has no CFBundleIdentifier")
    }
    return id
}
