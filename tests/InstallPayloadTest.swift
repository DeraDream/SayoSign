import Foundation

@main
struct InstallPayloadTest {
    static func main() {
        func payload(_ range: String?, size: Int64 = 100) -> InstallPayload {
            InstallPayload(size: size, range: range)
        }
        func headers(_ response: InstallPayload) -> String { String(decoding: response.header, as: UTF8.self) }
        let full = payload(nil)
        precondition(full.status == 200 && full.length == 100 && headers(full).contains("Accept-Ranges: bytes\r\n"))
        let part = payload(" Bytes=12-48 ")
        precondition(part.status == 206 && part.bytes == 12..<49)
        precondition(headers(part).contains("Content-Range: bytes 12-48/100\r\n"))
        precondition(headers(part).contains("Content-Length: 37\r\n"))
        precondition(payload("bytes=12-").bytes == 12..<100)
        precondition(payload("bytes=-33").bytes == 67..<100)
        precondition(payload("bytes=-130").bytes == 0..<100)
        precondition(payload("bytes=99-9223372036854775807").bytes == 99..<100)
        precondition(payload("bytes=4294967296-", size: 4294967298).length == 2)
        for value in ["bytes=100-", "bytes=-0", "bytes=900-1000"] {
            let invalid = payload(value)
            precondition(invalid.status == 416 && invalid.length == 0 && headers(invalid).contains("Content-Range: bytes */100\r\n"))
        }
        for value in ["items=1-5", "bytes=4-3", "bytes=-", "bytes=0-1,3-4", "bytes=a-b", "bytes=+4-5"] {
            precondition(payload(value).status == 200)
        }
        var coverage = InstallCoverage()
        precondition(!coverage.record(payload("bytes=50-")))
        precondition(!coverage.record(payload("bytes=50-")))
        precondition(!coverage.record(payload("bytes=0-30")))
        precondition(coverage.record(payload("bytes=28-49")))
        precondition(!coverage.record(payload("bytes=0-99", size: 120)))
        precondition(!coverage.record(payload("bytes=90-")))
        precondition(coverage.record(full))
        let os = OperatingSystemVersion(majorVersion: 16, minorVersion: 4, patchVersion: 1)
        for value in ["", "15.9", "16", "16.4", "16.4.1"] { precondition(InstallCompatibility.supports(value, current: os)) }
        for value in ["16.4.2", "16.10", "17", "invalid", "16..4"] { precondition(!InstallCompatibility.supports(value, current: os)) }
        for id in ["dev.sayo.App-2", "App"] { precondition(InstallCompatibility.validIdentifier(id)) }
        for id in ["", "com.*", "a..b", "dev app", "dev.x_1", "dev.a."] { precondition(!InstallCompatibility.validIdentifier(id)) }
        precondition(InstallCompatibility.wouldReplaceHost(source: "dev.test", target: "dev.fixed", installed: "dev.FIXED"))
        precondition(!InstallCompatibility.wouldReplaceHost(source: "dev.murk.sayosign", target: "dev.fixed", installed: "dev.fixed"))
        precondition(!InstallCompatibility.wouldReplaceHost(source: "dev.fixed", target: "dev.fixed", installed: "dev.fixed"))
        print("OTA and compatibility checks PASS")
    }
}
