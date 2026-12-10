import Foundation

/// Reads a file the person chose for an import away from the main thread, so the screen keeps moving, and within a
/// size the phone can hold: a ZIP unpacked or a CSV turned into rows takes several times its size in memory.
enum ImportFile {
    /// The most a chosen file, or a ZIP's files once unpacked, may hold. Far past any real export.
    static let limit = 200 << 20

    static let tooBig = RunlightError.local("That file is too big to read on this phone. Import it in the dashboard instead.")
    /// An import whose next step came back where it started, which would otherwise ask again for ever.
    static let stuck = RunlightError.local("The import stopped moving forward. Start it again later; what came across is kept.")

    /// Reads the file at `url` (one from a file picker, whose access is asked for here) and hands its bytes to `work`,
    /// all off the main thread.
    static func read<T: Sendable>(_ url: URL, _ work: @escaping @Sendable (Data) throws(RunlightError) -> T) async throws(RunlightError) -> T {
        let result = await Task.detached(priority: .userInitiated) { () -> Result<T, RunlightError> in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limit { return .failure(tooBig) }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return .failure(.local("That file couldn't be read.")) }
            do throws(RunlightError) { return .success(try work(data)) } catch { return .failure(error) }
        }.value
        return try result.get()
    }

    /// A CSV file's rows, read as UTF-8.
    static func rows(_ url: URL) async throws(RunlightError) -> [[String: String]] {
        try await read(url) { data throws(RunlightError) in
            guard let text = String(data: data, encoding: .utf8) else { throw .local("That file couldn't be read.") }
            return CSV.rows(text)
        }
    }
}
