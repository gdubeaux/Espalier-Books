import CryptoKit
import Foundation
import Security

/// Decides whether the kepubify file in the app may run. There are two ways to pass, and nothing else does:
///
/// - It's the exact file from kepubify's makers, as in an app that you build yourself.
/// - It's signed by the maker of Espalier Books, as in the app you can download. Apple asks for that signature, and it changes the
///   file, so its hash is another one there. The build only signs a file that had the right hash.
struct HelperCheck: Sendable {
    let sha256: String
    /// What the signature must meet, in macOS's own language for it. `nil` refuses every signed file.
    let requirement: String?

    /// The one the app uses.
    static let real = HelperCheck(sha256: Kepubify.pinnedSHA256, requirement: requirement(team: team))

    /// The Team ID in the signature of the app you can download. It's no secret: every signed app shows it. An app with another
    /// signature needs its own here. With none, no signed file passes.
    static let team = "7VVSV6Z6TQ"

    /// The name the helper is signed with.
    static let identifier = "\(AppInfo.identifier).kepubify-\(Kepubify.version.trimmingPrefix("v"))"

    /// A Developer ID signature of this team, whichever certificate it was made with. The next one has to work too.
    static func requirement(team: String) -> String? {
        team.isEmpty ? nil : """
            anchor apple generic and identifier "\(identifier)" \
            and certificate 1[field.1.2.840.113635.100.6.2.6] exists \
            and certificate leaf[field.1.2.840.113635.100.6.1.13] exists \
            and certificate leaf[subject.OU] = "\(team)"
            """
    }

    func accepts(_ file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file) else { return false }
        return SHA256.hash(data: data).hexString == sha256 || isSigned(file)
    }

    private func isSigned(_ file: URL) -> Bool {
        var wanted: SecRequirement?
        var code: SecStaticCode?
        guard let requirement, SecRequirementCreateWithString(requirement as CFString, [], &wanted) == errSecSuccess, let wanted,
              SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code else { return false }
        // Without the network: the app goes online only for Look Up.
        let flags: SecCSFlags = [.noNetworkAccess, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)]
        return SecStaticCodeCheckValidity(code, flags, wanted) == errSecSuccess
    }
}
