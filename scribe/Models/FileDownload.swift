import Foundation

/// Downloads one URL to a file, resuming from `<dest>.part` if an earlier attempt was interrupted.
/// The file only appears at `dest` once it's complete, so a half-written model is never mistaken for a ready one.
nonisolated final class FileDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let dest: URL
    private let part: URL
    private let progress: @Sendable (Double) -> Void
    private var handle: FileHandle?
    private var received: Int64 = 0
    private var expected: Int64 = 0
    private var continuation: CheckedContinuation<Void, Error>?

    private init(dest: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.dest = dest
        self.part = dest.appendingPathExtension("part")
        self.progress = progress
    }

    static func run(_ url: URL, to dest: URL, session: URLSession,
                    progress: @escaping @Sendable (Double) -> Void) async throws {
        let download = FileDownload(dest: dest, progress: progress)
        try await download.start(url, session: session)
    }

    private func start(_ url: URL, session: URLSession) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: part.path) { fm.createFile(atPath: part.path, contents: nil) }
        received = (try? fm.attributesOfItem(atPath: part.path)[.size] as? Int64) ?? 0

        var request = URLRequest(url: url)
        if received > 0 { request.setValue("bytes=\(received)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        task.delegate = self
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
        try fm.removeItemIfExists(at: dest)
        try fm.moveItem(at: part, to: dest)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 || status == 206 else {
            completionHandler(.cancel)
            finish(URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "Download failed (HTTP \(status))"]))
            return
        }
        do {
            let handle = try FileHandle(forWritingTo: part)
            if status == 200 { try handle.truncate(atOffset: 0); received = 0 }  // server ignored Range: start over
            try handle.seekToEnd()
            self.handle = handle
        } catch {
            completionHandler(.cancel)
            finish(error)
            return
        }
        expected = received + max(response.expectedContentLength, 0)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do { try handle?.write(contentsOf: data) } catch { dataTask.cancel(); finish(error); return }
        received += Int64(data.count)
        if expected > 0 { progress(Double(received) / Double(expected)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if error == nil, expected > 0, received != expected {
            finish(URLError(.cannotDecodeContentData, userInfo: [NSLocalizedDescriptionKey: "Downloaded file has the wrong size"]))
            return
        }
        finish(error)
    }

    private func finish(_ error: Error?) {
        try? handle?.close()
        handle = nil
        guard let continuation else { return }
        self.continuation = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }
}

extension FileManager {
    nonisolated func removeItemIfExists(at url: URL) throws {
        if fileExists(atPath: url.path) { try removeItem(at: url) }
    }
}
