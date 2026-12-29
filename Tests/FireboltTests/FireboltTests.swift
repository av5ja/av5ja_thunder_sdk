//
//  FireboltTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Alamofire
@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

internal final class FireboltTests: XCTestCase {
    override func setUp() {
        super.setUp()
        StubURLProtocol.handler = nil
    }

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    // MARK: - Error classification

    func testUnauthorizedStatus() async throws {
        try await assertFetch(status: 401) { error in
            guard case .Unauthorized? = error as? SPError else {
                return XCTFail("\(error)")
            }
        }
    }

    func testOtherStatusesAreNotUnauthorized() async throws {
        for status in [400, 403, 404, 429, 500, 503] {
            try await assertFetch(status: status) { error in
                guard case .StatusCode(_, status)? = error as? SPError else {
                    return XCTFail("\(status): \(error)")
                }
            }
        }
    }

    func testTransportErrors() async throws {
        StubURLProtocol.handler = { _ in .failure(URLError(.timedOut)) }
        try await assertFetchFails { XCTAssertEqual($0 as? SPError, .RequestTimeout) }
        StubURLProtocol.handler = { _ in .failure(URLError(.notConnectedToInternet)) }
        try await assertFetchFails { XCTAssertEqual($0 as? SPError, .SessionTaskFailed) }
    }

    func testDispatchClassifiesServerErrorAndDecodingFailure() async throws {
        let firebolt: Firebolt = try Self.firebolt()
        StubURLProtocol.handler = { $0.isSplatNet3 ? .success((200, Data("{}".utf8))) : .success((503, Data("{}".utf8))) }
        do {
            _ = try await firebolt.getCoopHistory()
            XCTFail("must throw")
        } catch SPError.StatusCode(_, let status) {
            XCTAssertEqual(status, 503)
        }

        StubURLProtocol.handler = { _ in .success((200, Data("{}".utf8))) }
        do {
            _ = try await firebolt.getCoopHistory()
            XCTFail("must throw")
        } catch SPError.DecodingFailed {
        }
    }

    func testCancellationIsPreserved() async throws {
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
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("must throw")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    func testErrorMappingPreservesCancellation() {
        let errors: [any Error] = [
            CancellationError(),
            URLError(.cancelled),
            AFError.explicitlyCancelled,
            AFError.sessionTaskFailed(error: URLError(.cancelled)),
            AFError.createURLRequestFailed(error: CancellationError()),
        ]
        for error in errors {
            XCTAssertTrue(SPError.map(error, response: nil) is CancellationError, "\(error)")
        }
    }

    // MARK: - Authentication

    func testMissingOrExpiredCredentialIsUnauthorizedWithoutHittingNetwork() async throws {
        StubURLProtocol.handler = { _ in
            XCTFail("must not send a request")
            return .failure(URLError(.badURL))
        }
        try await assertFetchFails(store: MemoryStore(nil)) { XCTAssertEqual($0 as? SPError, .Unauthorized) }
        let expired: UserInfo = try Self.expired(Self.credential("expired"))
        XCTAssertTrue(expired.requiresRefresh)
        try await assertFetchFails(store: MemoryStore(expired)) { XCTAssertEqual($0 as? SPError, .Unauthorized) }
    }

    func testCredentialLoadFailureIsNotUnauthorized() async throws {
        let store: MemoryStore = .init(nil)
        store.failure = StoreError()
        try await assertFetchFails(store: store) { XCTAssertTrue($0 is StoreError, "\($0)") }
    }

    func testInterceptorIsSharedAndTracksStoredCredential() throws {
        let store: MemoryStore = .init(try Self.credential("old"))
        let firebolt: Firebolt = Self.firebolt(store: store)
        let interceptor = try firebolt.authenticationInterceptor()
        XCTAssertTrue(try firebolt.authenticationInterceptor() === interceptor)
        XCTAssertEqual(interceptor.credential?.bulletToken.token, "old")

        store.credential = try Self.credential("new")
        XCTAssertTrue(try firebolt.authenticationInterceptor() === interceptor)
        XCTAssertEqual(interceptor.credential?.bulletToken.token, "new")
    }

    func testRetriesWithNewerStoredCredential() async throws {
        let store: MemoryStore = .init(try Self.credential("old"))
        let renewed: UserInfo = try Self.credential("new")
        StubURLProtocol.handler = { request in
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer new" else {
                store.credential = renewed
                return .success((401, Data("{}".utf8)))
            }
            return .success((200, Data("ok".utf8)))
        }
        let data: Data = try await Self.firebolt(store: store).fetch(CoopHistoryQuery())
        XCTAssertEqual(data, Data("ok".utf8))
    }

    func testRefreshAlwaysCompletesExactlyOnce() throws {
        let current: UserInfo = try Self.credential("current")
        let failing: MemoryStore = .init(nil)
        failing.failure = StoreError()
        let cases: [(store: MemoryStore, succeeds: Bool)] = [
            (MemoryStore(nil), false),
            (MemoryStore(current), false),
            (failing, false),
            (MemoryStore(try Self.credential("renewed")), true),
        ]
        for (store, succeeds) in cases {
            let results: Locked<[Bool]> = .init([])
            CredentialAuthenticator(store: store).refresh(current, for: .default, completion: { result in
                results.withValue({ $0.append((try? result.get()) != nil) })
            })
            XCTAssertEqual(results.withValue({ $0 }), [succeeds])
        }
    }

    // MARK: - configure

    func testConfigureSavesCredentialAndPropagatesFailures() throws {
        let store: MemoryStore = .init(nil)
        let gameWebToken: String = try Self.token()
        XCTAssertFalse(try Firebolt.configure(bulletToken: nil, gameWebToken: gameWebToken, version: "1", userAgent: "ua", store: store))
        XCTAssertNil(store.credential)
        XCTAssertTrue(try Firebolt.configure(bulletToken: "b", gameWebToken: gameWebToken, version: "1", userAgent: "ua", store: store))
        XCTAssertEqual(store.credential?.bulletToken.token, "b")
        XCTAssertThrowsError(try Firebolt.configure(bulletToken: "b", gameWebToken: "broken", version: "1", userAgent: "ua", store: store))

        store.failure = StoreError()
        XCTAssertThrowsError(try Firebolt.configure(bulletToken: "b", gameWebToken: gameWebToken, version: "1", userAgent: "ua", store: store)) { error in
            XCTAssertTrue(error is StoreError)
        }
    }
}
