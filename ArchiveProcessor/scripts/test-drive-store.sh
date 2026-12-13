#!/bin/bash
# test-drive-store.sh — offline unit test of DriveObjectStore against a MOCK Google Drive (no network,
# no OAuth). Compiles the REAL RelayObjectFormat + DriveClient + DriveObjectStore standalone (swiftc)
# against a stub RelayObjectStore protocol + an in-memory mock HTTPExecuting that simulates a Drive folder,
# and asserts the name→fileId mapping, idempotent overwrite, list-filtering, quarantine, and delete. The
# live Drive integration test is owner-gated (OAuth); this proves the store logic. Key-free, $0.
set -uo pipefail
. "$(dirname "$0")/../../ops/autonomous/heavy-enter.sh"
cd "$(dirname "$0")/.."
REPO="$PWD"; W=$(mktemp -d) || exit 1
trap 'rm -rf -- "$W"' EXIT
NET="$REPO/macOS/Sources/ArchiveProcessor/Net"
MODELS="$REPO/macOS/Sources/ArchiveProcessor/Models"
cat > "$W/main.swift" <<'SWIFT'
import Foundation

// Stub of the real RelayObjectStore (defined in FileRelayReceiver.swift, which can't compile standalone —
// it references CaptureSession). Signatures must match DriveObjectStore's conformance.
protocol RelayObjectStore: Sendable {
    func ensureSessionFolder() throws
    func publishEpoch(_ data: Data)
    func listNames() throws -> [String]
    func readData(_ name: String) -> Data?
    func exists(_ name: String) -> Bool
    func modificationDate(_ name: String) -> Date?
    func writeAtomic(_ name: String, _ data: Data)
    func delete(_ name: String)
    func quarantine(_ name: String)
}

// In-memory mock of Google Drive covering exactly the DriveClient calls DriveObjectStore makes. Test media
// is text, so multipart parsing can be string-based.
final class MockDrive: HTTPExecuting, @unchecked Sendable {
    struct File { var id: String; var name: String; var appProps: [String: String]; var parents: [String]; var media: Data; var mime: String }
    private var store: [String: File] = [:]
    private var seq = 0
    private let lock = NSLock()
    private func newId() -> String { seq += 1; return "f\(seq)" }
    private func props(_ m: [String: Any]) -> [String: String] {
        guard let d = m["appProperties"] as? [String: Any] else { return [:] }
        var o: [String: String] = [:]; for (k, v) in d { o[k] = "\(v)" }; return o
    }
    private func parentsOf(_ m: [String: Any]) -> [String] { (m["parents"] as? [Any])?.compactMap { $0 as? String } ?? [] }
    // Test seam: inject a raw file into the session folder (simulates a phone fileId-loss re-create that
    // leaves a coexisting same-relayName duplicate — Drive has no name uniqueness).
    func injectDup(_ name: String, rev: String, media: String) {
        lock.lock(); defer { lock.unlock() }
        let folder = store.values.first { $0.mime == "application/vnd.google-apps.folder" }
        let id = newId()
        store[id] = File(id: id, name: name, appProps: ["relayName": name, "relayToken": "TESTTK", "rev": rev],
                         parents: folder.map { [$0.id] } ?? [], media: Data(media.utf8), mime: "")
    }

    func execute(method: String, url: String, headers: [String: String], body: Data?) throws
        -> (status: Int, data: Data, headers: [String: String]) {
        lock.lock(); defer { lock.unlock() }
        let path = url
        func idFromFilesPath() -> String? {  // .../files/<id>?...
            guard let r = path.range(of: "/files/") else { return nil }
            let rest = path[r.upperBound...]
            return String(rest.prefix { $0 != "?" })
        }
        func json(_ o: Any) -> Data { try! JSONSerialization.data(withJSONObject: o) }

        if method == "POST", path.contains("/upload/drive/v3/files") {          // createFile (multipart)
            let ct = headers.first { $0.key.lowercased() == "content-type" }?.value ?? ""
            let boundary = ct.components(separatedBy: "boundary=").last ?? ""
            let s = String(data: body ?? Data(), encoding: .utf8) ?? ""
            let parts = s.components(separatedBy: "--\(boundary)")
            func content(_ p: String) -> String {
                guard let r = p.range(of: "\r\n\r\n") else { return "" }
                var c = String(p[r.upperBound...]); if c.hasSuffix("\r\n") { c = String(c.dropLast(1)) }; return c  // "\r\n" is ONE grapheme
            }
            let meta = (try? JSONSerialization.jsonObject(with: Data(content(parts[1]).utf8)) as? [String: Any]) ?? [:]
            let id = newId()
            store[id] = File(id: id, name: meta["name"] as? String ?? "", appProps: props(meta),
                             parents: parentsOf(meta), media: Data(content(parts[2]).utf8), mime: "")
            return (200, json(["id": id]), [:])
        }
        if method == "POST", path.contains("/drive/v3/files") {                  // createMetadata (folder)
            let meta = (try? JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any]) ?? [:]
            let id = newId()
            store[id] = File(id: id, name: meta["name"] as? String ?? "", appProps: props(meta),
                             parents: parentsOf(meta), media: Data(), mime: meta["mimeType"] as? String ?? "")
            return (200, json(["id": id]), [:])
        }
        if method == "PATCH", path.contains("/upload/drive/v3/files/"), let id = idFromFilesPath() {  // updateMedia
            store[id]?.media = body ?? Data()
            return (200, json(["id": id]), [:])
        }
        if method == "PATCH", let id = idFromFilesPath() {                       // updateAppProperties
            let meta = (try? JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any]) ?? [:]
            for (k, v) in props(meta) { store[id]?.appProps[k] = v }
            return (200, json(["id": id]), [:])
        }
        if method == "GET", path.contains("alt=media"), let id = idFromFilesPath() {  // getMedia
            return (200, store[id]?.media ?? Data(), [:])
        }
        if method == "GET", path.contains("/drive/v3/files?q=") {                // listFiles
            let q = (path.components(separatedBy: "?q=").last ?? "").removingPercentEncoding ?? ""
            func between(_ a: String, _ b: String) -> String? {
                guard let r1 = q.range(of: a) else { return nil }
                let rest = q[r1.upperBound...]
                guard let r2 = rest.range(of: b) else { return nil }
                return String(rest[..<r2.lowerBound])
            }
            var matched: [File]
            if q.contains("in parents"), let fid = between("'", "' in parents") {
                matched = store.values.filter { $0.parents.contains(fid) }
            } else if q.contains("relayToken"), let tok = between("value='", "'") {
                matched = store.values.filter { $0.mime == "application/vnd.google-apps.folder" && $0.appProps["relayToken"] == tok }
            } else { matched = [] }
            let files = matched.map { ["id": $0.id, "name": $0.name, "appProperties": $0.appProps] as [String: Any] }
            return (200, json(["files": files]), [:])
        }
        if method == "DELETE", let id = idFromFilesPath() {
            store[id] = nil; return (204, Data(), [:])
        }
        return (404, Data("{}".utf8), [:])
    }
}

var pass = true
func check(_ l: String, _ c: Bool) { print("  [\(c ? "PASS":"FAIL")] \(l)"); if !c { pass = false } }

let mock = MockDrive()
let client = DriveClient(http: mock, token: { "fake-access-token" })
let store: RelayObjectStore = DriveObjectStore(client: client, token: "TESTTK")

try! store.ensureSessionFolder()
store.writeAtomic("g1__7.json", Data("SIDE1".utf8))
store.writeAtomic("g1__7.jpg", Data("JPEG1".utf8))
check("list has both objects", Set(try! store.listNames()) == Set(["g1__7.json", "g1__7.jpg"]))
check("read sidecar bytes", store.readData("g1__7.json") == Data("SIDE1".utf8))
check("exists true / false", store.exists("g1__7.json") && !store.exists("nope.json"))

store.writeAtomic("g1__7.json", Data("SIDE2".utf8))                       // idempotent overwrite
check("overwrite updates bytes", store.readData("g1__7.json") == Data("SIDE2".utf8))
check("overwrite does NOT duplicate", (try! store.listNames()).filter { $0 == "g1__7.json" }.count == 1)

store.publishEpoch(Data("EPOCHBYTES".utf8))
check("publishEpoch writes _epoch.json", store.readData("_epoch.json") == Data("EPOCHBYTES".utf8))

store.quarantine("g1__7.jpg")                                            // flagged out of listing
check("quarantine removes from listing", !(try! store.listNames()).contains("g1__7.jpg"))

store.delete("g1__7.json")
check("delete removes object", !(try! store.listNames()).contains("g1__7.json") && store.readData("g1__7.json") == nil)

// Coexisting same-name duplicates (D7 fix): newest by rev survives, older is reaped, never re-ingested.
mock.injectDup("dup__9.json", rev: "1", media: "OLD")
mock.injectDup("dup__9.json", rev: "2", media: "NEW")
check("dup: newest rev survives (no stale revert)", store.readData("dup__9.json") == Data("NEW".utf8))
check("dup: listed exactly once (older reaped)", (try! store.listNames()).filter { $0 == "dup__9.json" }.count == 1)

// A wired start with no Drive configuration must never ask for a secret. A configured
// installation reads the refresh token first, so a missing/denied token cannot trigger a second read.
var lookedUp: [String] = []
func testCredential(_ account: String) -> String? {
    lookedUp.append(account)
    switch account {
    case DriveAuth.refreshTokenAccount: return "test-refresh"
    case DriveAuth.clientSecretAccount: return "test-secret"
    default: return nil
    }
}
check("blank client ID skips the Keychain", DriveAuth.RelayCredentials.read(clientID: " ", load: testCredential) == nil
      && lookedUp.isEmpty)
let unavailable = DriveAuth.RelayCredentials.read(clientID: "test-client") {
    lookedUp.append($0)
    return nil
}
check("unavailable token skips the client secret", unavailable == nil && lookedUp == [DriveAuth.refreshTokenAccount])
lookedUp.removeAll()
let credentials = DriveAuth.RelayCredentials.read(clientID: " test-client ", load: testCredential)
check("configured Drive reads each needed test credential once",
      lookedUp == [DriveAuth.refreshTokenAccount, DriveAuth.clientSecretAccount])

struct MockOAuth: HTTPExecuting {
    func execute(method: String, url: String, headers: [String: String], body: Data?) throws
        -> (status: Int, data: Data, headers: [String: String]) {
        let form = Set(String(decoding: body ?? Data(), as: UTF8.self).split(separator: "&"))
        guard method == "POST", url == "https://oauth2.googleapis.com/token",
              form == ["client_id=test%2Dclient", "client_secret=test%2Dsecret",
                       "refresh_token=test%2Drefresh", "grant_type=refresh%5Ftoken"]
        else { return (400, Data(), [:]) }
        return (200, Data(#"{"access_token":"test-access"}"#.utf8), [:])
    }
}
final class VaultDouble: @unchecked Sendable {
    private let lock = NSLock()
    var storedRefresh: String?
    var allowSave = true
    var allowDelete = true
    var tokenVault: DriveAuth.TokenVault {
        DriveAuth.TokenVault(
            save: { token in
                self.lock.withLock {
                    guard self.allowSave else { return false }
                    self.storedRefresh = token
                    return true
                }
            },
            delete: {
                self.lock.withLock {
                    guard self.allowDelete else { return false }
                    self.storedRefresh = nil
                    return true
                }
            }
        )
    }
    func readRelayCredentials() -> DriveAuth.RelayCredentials? {
        DriveAuth.RelayCredentials.read(clientID: "test-client") { account in
            switch account {
            case DriveAuth.refreshTokenAccount: return self.lock.withLock { self.storedRefresh }
            case DriveAuth.clientSecretAccount: return "test-secret"
            default: return nil
            }
        }
    }
}

struct ExchangeOAuth: HTTPExecuting {
    let responseJSON: String
    func execute(method: String, url: String, headers: [String: String], body: Data?) throws
        -> (status: Int, data: Data, headers: [String: String]) {
        guard method == "POST", url == "https://oauth2.googleapis.com/token" else { return (404, Data(), [:]) }
        return (200, Data(responseJSON.utf8), [:])
    }
}

if let credentials {
    let vault = VaultDouble()
    vault.storedRefresh = credentials.refreshToken
    let auth = DriveAuth(clientId: credentials.clientID, clientSecret: credentials.clientSecret,
                         refreshToken: credentials.refreshToken, http: MockOAuth(), vault: vault.tokenVault)
    check("configured Drive exchanges the test refresh token", (try? auth.accessToken()) == "test-access")
    check("Drive reuses its access token", (try? auth.accessToken()) == "test-access")

    // S-270: refused delete must return false and leave both vault and live instance truthful.
    vault.allowDelete = false
    check("S-270: refused sign-out delete returns false", !auth.signOut())
    check("S-270: failed sign-out preserves access token", (try? auth.accessToken()) == "test-access")
    check("S-270: fresh relay still reads persisted token after refused delete",
          vault.readRelayCredentials()?.refreshToken == "test-refresh")

    // S-270: successful delete control.
    vault.allowDelete = true
    check("S-270: successful sign-out returns true", auth.signOut())
    check("sign-out clears the access token", (try? auth.accessToken()) == nil)
    check("S-270: fresh relay sees nil after successful sign-out", vault.readRelayCredentials() == nil)

    // S-270: already-signed-out control succeeds cleanly.
    check("S-270: already-signed-out sign-out returns true", auth.signOut())

    // S-270: Mac sign-in exchange with no replacement refresh token must fail closed.
    let noRefreshAuth = DriveAuth(clientId: "test-client", clientSecret: "test-secret",
                                  http: ExchangeOAuth(responseJSON: #"{"access_token":"at-only"}"#),
                                  vault: vault.tokenVault)
    var noRefreshFailed = false
    do {
        try noRefreshAuth.completeSignIn(code: "c1", verifier: "v1", redirect: "http://127.0.0.1:9999")
    } catch DriveError.missingRefreshToken {
        noRefreshFailed = true
    } catch {}
    check("S-270: exchange with no refresh_token throws missingRefreshToken", noRefreshFailed)
    check("S-270: missing refresh_token leaves fresh relay signed out", vault.readRelayCredentials() == nil)

    // S-270: Mac sign-in exchange with refused vault save must fail closed.
    vault.allowSave = false
    let refusedSaveAuth = DriveAuth(clientId: "test-client", clientSecret: "test-secret",
                                    http: ExchangeOAuth(responseJSON: #"{"access_token":"at2","refresh_token":"rt-new"}"#),
                                    vault: vault.tokenVault)
    var saveRefusedFailed = false
    do {
        try refusedSaveAuth.completeSignIn(code: "c2", verifier: "v2", redirect: "http://127.0.0.1:9999")
    } catch DriveError.keychainSaveFailed {
        saveRefusedFailed = true
    } catch {}
    check("S-270: refused token-vault save throws keychainSaveFailed", saveRefusedFailed)
    check("S-270: refused save leaves fresh relay signed out", vault.readRelayCredentials() == nil)

    // S-270: successful save control persists the replacement token for a fresh relay instance.
    vault.allowSave = true
    let okSaveAuth = DriveAuth(clientId: "test-client", clientSecret: "test-secret",
                               http: ExchangeOAuth(responseJSON: #"{"access_token":"at3","refresh_token":"rt-saved"}"#),
                               vault: vault.tokenVault)
    let savedOK = (try? okSaveAuth.completeSignIn(code: "c3", verifier: "v3", redirect: "http://127.0.0.1:9999")) != nil
    check("S-270: successful exchange + save completes without error", savedOK)
    check("S-270: fresh relay reads newly saved refresh token",
          vault.readRelayCredentials()?.refreshToken == "rt-saved")
} else {
    check("configured Drive produced relay credentials", false)
}

print(pass ? "DRIVE STORE (mock): PASS" : "DRIVE STORE (mock): FAIL")
exit(pass ? 0 : 1)
SWIFT
if clang -c "$MODELS/KeychainQuery.m" -o "$W/KeychainQuery.o" \
  && swiftc -import-objc-header "$MODELS/KeychainQuery.h" "$W/KeychainQuery.o" \
      "$MODELS/KeychainHelper.swift" "$NET/RelayObjectFormat.swift" "$NET/DriveClient.swift" \
      "$NET/DriveAuth.swift" "$NET/DriveObjectStore.swift" "$W/main.swift" -o "$W/ds" 2>"$W/err"; then
  ARCHIVEPROC_HEADLESS=1 "$W/ds"
else echo "  [FAIL] compile:"; head -25 "$W/err"; exit 1; fi
