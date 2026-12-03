import Darwin
import Foundation
import XCTest
@testable import PaseoPet

final class DaemonAuthenticationTests: XCTestCase {
    @MainActor
    func testHelloAdvertisesPluginProvidersAndSeparatesLocalTokenFromPassword() async {
        let hello = DaemonConnection.helloMessage(clientId: "test", authentication: .localCredential("local-token"))
        XCTAssertEqual(hello["capabilities"] as? [String: Bool], ["all_providers": true])
        XCTAssertEqual(hello["auth"] as? [String: String], ["kind": "localCredential", "token": "local-token"])
        let password = DaemonConnection.helloMessage(clientId: "test", authentication: .password("spaces / unicode 密码"))
        XCTAssertEqual(password["auth"] as? [String: String], ["kind": "password", "password": "spaces / unicode 密码"])
        XCTAssertNil(DaemonConnection.helloMessage(clientId: "test", authentication: nil)["auth"])
    }

    func testRotatingLocalCredentialIsReadAgainAndOverridesStaleSavedPassword() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let credential = home.appendingPathComponent("local-credential")
        let metadata: [String: Any] = ["uid": getuid(), "listen": "0.0.0.0:6767"]
        try JSONSerialization.data(withJSONObject: metadata).write(to: home.appendingPathComponent("paseo.pid"))
        try "first-token\n".write(to: credential, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: credential.path)
        XCTAssertEqual(CredentialStore.daemonAuthentication(port: "6767", environment: ["PASEO_HOME": home.path]), .localCredential("first-token"))
        try "rotated-token\n".write(to: credential, atomically: false, encoding: .utf8)
        XCTAssertEqual(CredentialStore.daemonAuthentication(port: "6767", environment: ["PASEO_HOME": home.path]), .localCredential("rotated-token"))
        XCTAssertEqual(CredentialStore.daemonAuthentication(port: "6767", environment: ["PASEO_HOME": home.path, "PASEO_PASSWORD": " explicit "]), .password("explicit"))
        XCTAssertNil(CredentialStore.loadLocalCredential(paseoHome: home, port: "6768"))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: credential.path)
        XCTAssertNil(CredentialStore.loadLocalCredential(paseoHome: home, port: "6767"))
    }
}
