import Foundation
import Testing
@testable import scribe

/// Serves fake model bytes and honors Range requests, so downloads run without the network.
nonisolated final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var requestedRanges: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var data = Self.body
        var status = 200
        if let range = request.value(forHTTPHeaderField: "Range") {
            Self.requestedRanges.append(range)
            let start = Int(range.dropFirst("bytes=".count).dropLast()) ?? 0
            data = data.subdata(in: start..<data.count)
            status = 206
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Length": "\(data.count)"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor @Suite(.serialized)
struct ModelStoreTests {
    let dir = FileManager.default.temporaryDirectory.appending(path: "scribe-tests-\(UUID().uuidString)")
    let catalog = try! ModelCatalog.decode(Data("""
        { "whisper": [ { "id": "tiny.en", "name": "Tiny", "approxMB": 1, "note": "" } ],
          "llm": [ { "id": "org/model", "name": "M", "approxMB": 1, "note": "" } ],
          "vadFile": "vad.bin", "defaultWhisper": "tiny.en", "defaultLLM": "org/model" }
        """.utf8))

    func makeStore() -> ModelStore {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return ModelStore(catalog: catalog, baseDir: dir, session: URLSession(configuration: config))
    }

    func waitUntilSettled(_ store: ModelStore, _ model: CatalogModel) async {
        for _ in 0..<200 {
            if case .downloading = store.state(of: model) { try? await Task.sleep(for: .milliseconds(10)) } else { return }
        }
    }

    @Test func bundledCatalogParses() {
        let bundled = ModelCatalog.bundled
        #expect(bundled.whisper.map(\.id).contains(bundled.defaultWhisper))
        #expect(bundled.llm.map(\.id).contains(bundled.defaultLLM))
        #expect(bundled.llm.allSatisfy { $0.kind == .llm })
        #expect(bundled.whisper.allSatisfy { $0.kind == .whisper })
    }

    @Test func downloadVerifyDelete() async throws {
        StubProtocol.body = Data(repeating: 7, count: 100_000)
        let store = makeStore()
        let model = try #require(store.model(id: "tiny.en"))
        var verified = false
        store.verify = { _, url in verified = FileManager.default.fileExists(atPath: url.path) }
        #expect(store.state(of: model) == .notDownloaded)

        store.download(model)
        await waitUntilSettled(store, model)
        #expect(store.state(of: model) == .ready)
        #expect(verified)
        #expect(try Data(contentsOf: store.localURL(for: model)) == StubProtocol.body)
        #expect(FileManager.default.fileExists(atPath: store.vadURL.path))

        // Survives a "restart": a new store sees the file on disk.
        #expect(makeStore().state(of: model) == .ready)

        store.delete(model)
        #expect(store.state(of: model) == .notDownloaded)
        #expect(!FileManager.default.fileExists(atPath: store.localURL(for: model).path))
    }

    @Test func resumesFromPartialFile() async throws {
        StubProtocol.body = Data((0..<50_000).map { UInt8($0 % 251) })
        StubProtocol.requestedRanges = []
        let store = makeStore()
        let model = try #require(store.model(id: "tiny.en"))
        let part = store.localURL(for: model).appendingPathExtension("part")
        try FileManager.default.createDirectory(at: part.deletingLastPathComponent(), withIntermediateDirectories: true)
        try StubProtocol.body.prefix(20_000).write(to: part)

        store.download(model)
        await waitUntilSettled(store, model)
        #expect(StubProtocol.requestedRanges.contains("bytes=20000-"))
        #expect(try Data(contentsOf: store.localURL(for: model)) == StubProtocol.body)
    }

    @Test func modelThatFailsToLoadIsDeletedAsCorrupt() async throws {
        StubProtocol.body = Data(repeating: 1, count: 1000)
        let store = makeStore()
        let model = try #require(store.model(id: "tiny.en"))
        store.verify = { _, _ in throw SpeechError.modelLoadFailed("x") }

        store.download(model)
        await waitUntilSettled(store, model)
        guard case .failed(let message) = store.state(of: model) else { Issue.record("expected failure"); return }
        #expect(message.contains("corrupt"))
        #expect(!FileManager.default.fileExists(atPath: store.localURL(for: model).path))
    }
}

/// Real Hugging Face download of tiny.en (78 MB). Run with: TEST_RUNNER_SCRIBE_NETWORK_TESTS=1 xcodebuild test …
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["SCRIBE_NETWORK_TESTS"] != nil))
func realWhisperDownloadLoads() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "scribe-net-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = ModelStore(baseDir: dir)
    let model = try #require(store.model(id: "tiny.en"))
    store.verify = { _, url in
        let engine = WhisperEngine()
        try await engine.load(modelURL: url, vadModelURL: nil)
        await engine.unload()
    }
    store.download(model)
    while case .downloading = store.state(of: model) { try await Task.sleep(for: .milliseconds(200)) }
    #expect(store.state(of: model) == .ready)
    #expect(FileManager.default.fileExists(atPath: store.vadURL.path))
}
