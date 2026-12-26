import Foundation

// swiftc app/Sources/WirelessHTTP.swift tests/WirelessHTTPTest.swift -o /tmp/wireless-http-test
@main
struct WirelessHTTPTest {
    static func main() throws {
        func check(_ condition: Bool) { precondition(condition) }
        func parse(_ text: String) throws -> WirelessRequest {
            guard let result = try WirelessRequest.parse(Data(text.utf8)) else { fatalError("Incomplete fixture") }
            return result.0
        }
        func rejects(_ text: String, _ status: Int) {
            do {
                _ = try WirelessRequest.parse(Data(text.utf8))
                fatalError("Accepted malformed request")
            } catch let error as WirelessRequest.Failure { precondition(error.status == status) }
            catch { fatalError("Unexpected error: \(error)") }
        }
        let authority = "192.168.1.2:8080"
        let head = "POST /api/upload HTTP/1.1\r\nHost: \(authority)\r\nContent-Length: 4\r\nX-SayoSign-Transfer: 1\r\nX-Filename: Test.ipa\r\n\r\n"
        for cut in 0..<head.utf8.count {
            check(try WirelessRequest.parse(Data(head.utf8.prefix(cut))) == nil)
        }
        let (request, body) = try WirelessRequest.parse(Data((head + "PK12").utf8))!
        precondition(body == Data("PK12".utf8) && request.length == 4)
        precondition(request.acceptsOrigin(authority: authority))
        precondition(!request.acceptsOrigin(authority: "evil.example:8080"))
        check(try parse("GET / HTTP/1.1\r\nHost: \(authority)\r\n\r\n").acceptsOrigin(authority: authority))
        check(try !parse("GET / HTTP/1.1\r\nHost: attacker.example\r\n\r\n").acceptsOrigin(authority: authority))
        check(try !parse("GET / HTTP/1.1\r\nHost: \(authority)\r\nOrigin: http://evil.example\r\n\r\n").acceptsOrigin(authority: authority))
        check(try !parse("POST /api/auth HTTP/1.1\r\nHost: \(authority)\r\nContent-Length: 6\r\n\r\n").acceptsOrigin(authority: authority))
        check(try !parse("GET / HTTP/1.1\r\n\r\n").acceptsOrigin(authority: authority))
        rejects("POST /api/upload HTTP/1.1\r\nHost: x\r\n\r\n", 411)
        for size in ["-1", "+1", "1,1", "9223372036854775808", "a"] {
            rejects("POST / HTTP/1.1\r\nContent-Length: \(size)\r\n\r\n", 400)
        }
        rejects("POST / HTTP/1.1\r\nContent-Length: 4294967297\r\n\r\n", 413)
        check(try parse("POST / HTTP/1.1\r\nContent-Length: 4294967296\r\n\r\n").length == WirelessRequest.uploadLimit)
        rejects("POST / HTTP/1.1\r\nContent-Length: 1\r\ncontent-length: 2\r\n\r\n", 400)
        rejects("POST / HTTP/1.1\r\nContent-Length: 1\r\nTransfer-Encoding: chunked\r\n\r\n", 400)
        rejects("POST / HTTP/1.1\r\nContent-Length: 1\r\nExpect: 100-continue\r\n\r\n", 400)
        rejects("GET / HTTP/1.1\r\nContent-Length: 1\r\n\r\n", 400)
        rejects("GET / HTTP/1.1\r\nHost : x\r\n\r\n", 400)
        rejects("GET / HTTP/1.1\r\nHost: x\r\n folded\r\n\r\n", 400)
        rejects("GET / HTTP/1.1\r\n" + String(repeating: "x", count: WirelessRequest.headerLimit), 431)
        rejects("GET / HTTP/1.1\r\nX: " + String(repeating: "x", count: WirelessRequest.headerLimit) + "\r\n\r\n", 431)

        precondition(WirelessRequest.filename("%E6%B5%8B%E8%AF%95.ipa") == "测试.ipa")
        precondition(WirelessRequest.filename("APP.IPA") == "APP.IPA")
        precondition(WirelessRequest.pluginFilename("Example.DYLIB") == "Example.DYLIB")
        precondition(WirelessRequest.pluginFilename("Example.deb") == "Example.deb")
        precondition(WirelessRequest.pluginFilename("..%2Fbad.deb") == nil)
        precondition(WirelessRequest.pluginFilename("bad.ipa") == nil)
        precondition(WirelessRequest.frameworkArchiveFilename("Widget.framework.zip") == "Widget.framework.zip")
        precondition(WirelessRequest.frameworkArchiveFilename("..%2FWidget.framework.zip") == nil)
        precondition(WirelessRequest.frameworkArchiveFilename(".framework.zip") == nil)
        precondition(WirelessRequest.frameworkArchiveFilename("widget.zip") == nil)
        for name in ["a.zip", "../a.ipa", "..%2Fa.ipa", "a%5Cb.ipa", "a%00.ipa", "a%0D%0A.ipa", "%ZZ.ipa", String(repeating: "x", count: 181) + ".ipa"] {
            precondition(WirelessRequest.filename(name) == nil)
        }
        let cookie = try parse("GET /api/transfers HTTP/1.1\r\nCookie: other=x; sayo_transfer=token; rest=z\r\n\r\n")
        precondition(cookie.session == "token")

        let now = Date(timeIntervalSince1970: 10000)
        var access = WirelessAccess()
        let token = try access.authenticate("123456", expected: "123456", now: now)
        precondition(access.permits(token, now: now.addingTimeInterval(100)))
        precondition(!access.permits(nil, now: now))
        precondition(!access.permits("invalid", now: now))
        precondition(!access.permits(token, now: now.addingTimeInterval(1901)))
        var guesses = WirelessAccess()
        for _ in 0..<10 {
            do { _ = try guesses.authenticate("000000", expected: "123456", now: now); fatalError() }
            catch let error as WirelessRequest.Failure { precondition(error.status == 401) }
        }
        do { _ = try guesses.authenticate("123456", expected: "123456", now: now); fatalError() }
        catch let error as WirelessRequest.Failure { precondition(error.status == 429) }
        _ = try guesses.authenticate("123456", expected: "123456", now: now.addingTimeInterval(61))
        var restarted = WirelessAccess()
        precondition(!restarted.permits(token, now: now))
        var limited = WirelessAccess()
        var tokens: [String] = []
        for n in 0..<5 {
            tokens.append(try limited.authenticate("123456", expected: "123456", now: now.addingTimeInterval(Double(n))))
        }
        precondition(!limited.permits(tokens[0], now: now.addingTimeInterval(5)))
        precondition(limited.permits(tokens[4], now: now.addingTimeInterval(5)))
        precondition(WirelessTransferRecord(id: UUID(), name: "Tweak.DEB", total: 1).importedDestinationKey == "Added to plugin library")
        precondition(WirelessTransferRecord(id: UUID(), name: "Kit.framework.zip", total: 1).importedDestinationKey == "Added to plugin library")
        precondition(WirelessTransferRecord(id: UUID(), name: "Test.ipa", total: 1).importedDestinationKey == "Added to library")
        let record = WirelessTransferRecord(id: UUID(), name: "Test.ipa", total: 100)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as! [String: Any]
        precondition(Set(json.keys) == ["id", "name", "total", "received", "stage"])
        print("Wireless HTTP parser, origin checks, filenames, sessions and rate limits PASS")
    }
}
