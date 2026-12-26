import ActivityKit
import Foundation

@available(iOS 16.1, *)
struct DownloadActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var status: String
        var received: Int64
        var expected: Int64
    }
    var downloadID: String
    var name: String
}
