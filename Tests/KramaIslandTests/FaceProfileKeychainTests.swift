import Security
import XCTest
@testable import KramaIsland

final class FaceProfileKeychainTests: XCTestCase {
    func testProfileLifecycleInIsolatedKeychain() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let password = UUID().uuidString
        var isolated: SecKeychain?
        let status = SecKeychainCreate(directory.appendingPathComponent("fixture.keychain").path,
                                       UInt32(password.utf8.count), password, false, nil, &isolated)
        XCTAssertEqual(status, errSecSuccess)
        let keychain = try XCTUnwrap(isolated)
        defer { SecKeychainDelete(keychain) }
        let store = FaceProfileKeychain(query: [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "KramaIslandTests." + UUID().uuidString,
            kSecAttrAccount as String: "fixture",
            kSecMatchSearchList as String: [keychain],
            kSecUseKeychain as String: keychain
        ])

        XCTAssertNil(try store.load())
        let original = Data("synthetic archive".utf8)
        try store.save(original)
        XCTAssertEqual(try store.load(), original)
        let replacement = Data("replacement archive".utf8)
        try store.save(replacement)
        XCTAssertEqual(try store.load(), replacement)
        try store.delete()
        XCTAssertNil(try store.load())
        try store.delete()
    }

    func testDeniedUpdateNeverAttemptsInsertion() {
        for status in [errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled] {
            XCTAssertThrowsError(try FaceProfileKeychain.upsert(update: { status }, insert: {
                XCTFail("Only a missing item permits insertion")
                return errSecSuccess
            })) { XCTAssertEqual(($0 as NSError).code, Int(status)) }
        }
    }

    func testConcurrentInsertRetriesTheUpdate() throws {
        var calls = 0
        try FaceProfileKeychain.upsert(update: {
            calls += 1
            return calls == 1 ? errSecItemNotFound : errSecSuccess
        }, insert: { errSecDuplicateItem })
        XCTAssertEqual(calls, 2)
    }
}
