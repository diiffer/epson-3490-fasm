import Foundation

@main
struct ReleaseFlow {
    static func main() {
        let version = ReleaseVersion("0.27.0")!
        precondition(version > ReleaseVersion("v0.9.9")!)
        precondition(version == ReleaseVersion("v0.27.0")!)
        for invalid in ["","V0.17","0.1.","v1.2.3-beta","v..","-1.0.0","99999999999999.0.0"] {
            precondition(ReleaseVersion(invalid) == nil)
        }
        let release = #"{"tag_name":"v0.28.1","draft":false,"prerelease":false}"#
        precondition(ReleaseVersion.published(Data(release.utf8))! > version)
        for key in ["draft","prerelease"] {
            let body = release.replacingOccurrences(of:key+"\":false",with:key+"\":true")
            precondition(ReleaseVersion.published(Data(body.utf8)) == nil)
        }
        precondition(ReleaseVersion.published(Data("{}".utf8)) == nil)
        print("Release metadata, version ordering and invalid responses OK")
    }
}
