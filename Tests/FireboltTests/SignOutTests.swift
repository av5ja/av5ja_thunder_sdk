//
//  SignOutTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

internal final class SignOutTests: XCTestCase {
    override func setUp() {
        super.setUp()
        StubURLProtocol.handler = nil
    }

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    func testSignOutClearsStoredAndCachedCredential() async throws {
        let store: MemoryStore = try .init(Self.credential("token"))
        let firebolt: Firebolt = Self.firebolt(store: store)
        let interceptor = try firebolt.authenticationInterceptor()
        XCTAssertNotNil(interceptor.credential)

        try firebolt.signOut()
        XCTAssertNil(store.credential)
        XCTAssertNil(interceptor.credential)

        StubURLProtocol.handler = { _ in
            XCTFail("must not send a request after signing out")
            return .failure(URLError(.badURL))
        }
        do {
            _ = try await firebolt.fetch(CoopHistoryQuery())
            XCTFail("must throw")
        } catch let error as SPError {
            XCTAssertTrue(error.matches(.Unauthorized), "\(error)")
        }
    }

    func testSignOutCancelsActiveRequests() async throws {
        let started: XCTestExpectation = expectation(description: "request started")
        StubURLProtocol.handler = { _ in
            started.fulfill()
            return nil
        }
        let firebolt: Firebolt = try Self.firebolt()
        let task: Task<Data, any Error> = Task {
            try await firebolt.fetch(CoopHistoryQuery())
        }
        await fulfillment(of: [started], timeout: 5)
        try firebolt.signOut()
        do {
            _ = try await task.value
            XCTFail("must throw")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    func testSignOutIsIdempotentAndAllowsSigningInAgain() async throws {
        let store: MemoryStore = .init(nil)
        let firebolt: Firebolt = Self.firebolt(store: store)
        try firebolt.signOut()
        try firebolt.signOut()

        store.credential = try Self.credential("new")
        StubURLProtocol.handler = { request in
            .success((request.value(forHTTPHeaderField: "Authorization") == "Bearer new" ? 200 : 500, Data("ok".utf8)))
        }
        let data: Data = try await firebolt.fetch(CoopHistoryQuery())
        XCTAssertEqual(data, Data("ok".utf8))
    }

    func testSignOutPropagatesStoreFailureAndCanBeRetried() throws {
        let store: MemoryStore = try .init(Self.credential("token"))
        let firebolt: Firebolt = Self.firebolt(store: store)
        store.failure = StoreError()
        XCTAssertThrowsError(try firebolt.signOut()) { error in
            XCTAssertTrue(error is StoreError, "\(error)")
        }
        XCTAssertNotNil(store.credential)

        store.failure = nil
        try firebolt.signOut()
        XCTAssertNil(store.credential)
    }

    /// 他のインスタンスから保存先が削除された場合も、次のリクエストから反映される
    func testClearingStoreIsReflectedInExistingInstance() throws {
        let store: MemoryStore = try .init(Self.credential("token"))
        let firebolt: Firebolt = Self.firebolt(store: store)
        XCTAssertNotNil(try firebolt.authenticationInterceptor().credential)
        try store.clear()
        XCTAssertNil(try firebolt.authenticationInterceptor().credential)
    }
}
