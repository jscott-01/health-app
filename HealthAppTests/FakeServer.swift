import Foundation
import XCTest
@testable import HealthApp

/// Answers every request the app makes, so tests never reach a real server.
/// `FakeServerTestCase` installs and resets it around each test.
final class FakeServer: URLProtocol {
    struct State {
        var failGets = false
        var failPuts = false
        /// Requests to these paths fail, whatever their method.
        var failPaths: Set<String> = []
        /// Reply bodies by path, except for PUTs; a calendar with nothing
        /// stored otherwise.
        var replies: [String: String] = [:]
        /// While set, GETs wait on it before replying.
        var gate: DispatchSemaphore?
        /// Methods of the requests received, in order.
        var requests: [String] = []
        var lastPutBody = Data()
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored = State()

    /// Requests arrive on a URL loading thread, hence the lock.
    static var state: State {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    static func update(_ change: (inout State) -> Void) {
        lock.withLock { change(&stored) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let method = request.httpMethod ?? ""
        let body = Self.readBody(of: request)
        Self.update {
            $0.requests.append(method)
            if method == "PUT" { $0.lastPutBody = body }
        }
        if method == "GET" { Self.state.gate?.wait() }

        let state = Self.state
        let url = request.url!
        let failing = state.failPaths.contains(url.path)
            || (method == "PUT" ? state.failPuts : state.failGets)
        let reply = method == "PUT" ? "" : state.replies[url.path] ?? #"{"slots":[],"day_counts":[]}"#
        let response = HTTPURLResponse(url: url, statusCode: failing ? 500 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession hands a request's body to a URLProtocol as a stream.
    private static func readBody(of request: URLRequest) -> Data {
        guard let stream = request.httpBodyStream else { return request.httpBody ?? Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return data }
            data.append(buffer, count: count)
        }
    }
}

@MainActor
class FakeServerTestCase: XCTestCase {
    override func setUp() async throws {
        FakeServer.state = FakeServer.State()
        URLProtocol.registerClass(FakeServer.self)
    }

    override func tearDown() async throws {
        URLProtocol.unregisterClass(FakeServer.self)
    }

    /// Lands a coordinator's unsent edits. Its debounced save, or a retry of
    /// one that failed, would otherwise reach the server during a later test.
    func finishSaving(_ coordinator: MealPlanningCoordinator) async {
        FakeServer.state = FakeServer.State()
        await coordinator.flushPendingSave()
    }

    /// A fixed Monday, so results don't depend on the day the tests run.
    let monday = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 1))!

    func day(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: monday)!
    }

    func slot(_ dayOffset: Int, _ index: Int) -> MealSlotKey {
        MealSlotKey(date: day(dayOffset), index: index)
    }

    /// Lets other tasks run until `condition` holds.
    func wait(
        upTo seconds: TimeInterval = 10, for condition: () -> Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}
