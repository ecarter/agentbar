import Foundation

/// Whether this copy may update itself. Only a release carries a feed address, so a copy someone
/// built never replaces itself with ours; and it has to be the one installed copy, since an update
/// replaces the app where it is.
public enum UpdatePolicy {
    public static func feed(_ info: [String: Any], installed: Bool, otherCopy: URL?) -> URL? {
        guard installed, otherCopy == nil,
              let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
              let text = info["SUFeedURL"] as? String, let url = URL(string: text),
              url.scheme == "https", url.host?.isEmpty == false
        else { return nil }
        return url
    }
}
