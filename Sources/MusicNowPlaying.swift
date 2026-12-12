import Foundation

struct NowPlayingSnapshot {
    let title: String
    let artist: String
    let isPlaying: Bool
    let elapsed: Double
    let duration: Double
}

/// Reads macOS Now Playing through the vendored MediaRemoteMini adapter.
/// The adapter exposes the timestamp of the now-playing info, which lets us
/// compute the real playback position even when NetEase reports elapsedTime=0.
/// Ported from TouchFlow; the helper files live in the app bundle under
/// `Contents/Resources/nowplaying`.
final class SystemNowPlaying {
    static let shared = SystemNowPlaying()

    private let lock = NSLock()

    private var adapterScriptURL: URL? {
        candidates("read-nowplaying.pl").first
    }

    private var adapterDylibURL: URL? {
        candidates("MediaRemoteMini.dylib").first
    }

    private func candidates(_ name: String) -> [URL] {
        let fm = FileManager.default
        var roots: [URL] = []
        if let resources = Bundle.main.resourceURL {
            roots.append(resources.appendingPathComponent("nowplaying"))
        }
        roots.append(Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/nowplaying"))
        // Running the raw binary out of the source tree (TBP dev loop).
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        roots.append(cwd.appendingPathComponent("Resources/nowplaying"))
        roots.append(cwd.appendingPathComponent("vendor/mediaremote-mini/build/mediaremote-mini"))
        var urls: [URL] = []
        for root in roots {
            let candidate = root.appendingPathComponent(name)
            if fm.fileExists(atPath: candidate.path) { urls.append(candidate) }
        }
        return urls
    }

    func snapshot() -> NowPlayingSnapshot? {
        lock.lock()
        defer { lock.unlock() }

        if let script = adapterScriptURL, let dylib = adapterDylibURL,
           let data = run("/usr/bin/perl", [script.path, dylib.path]),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let title = object["title"] as? String, !title.isEmpty {
            let artist = object["artist"] as? String ?? ""
            let rate = (object["playbackRate"] as? NSNumber)?.doubleValue ?? 0
            let duration = (object["duration"] as? NSNumber)?.doubleValue ?? 0
            var elapsed = (object["elapsedTime"] as? NSNumber)?.doubleValue ?? 0
            if rate > 0.01, let stamp = object["timestamp"] as? String,
               let date = Self.parseTimestamp(stamp) {
                elapsed += max(0, Date().timeIntervalSince(date))
            }
            if duration > 0 { elapsed = min(elapsed, duration) }
            return NowPlayingSnapshot(title: title, artist: artist,
                                      isPlaying: rate > 0.01,
                                      elapsed: max(0, elapsed),
                                      duration: duration)
        }
        return nil
    }

    /// Sends MediaRemote's "toggle play/pause" command.  Unlike *reading* the
    /// now-playing info, this works from an ad-hoc signed binary, so it can be
    /// called in-process instead of spawning a helper.
    @discardableResult
    func togglePlayPause() -> Bool {
        guard let url = CFURLCreateWithFileSystemPath(
                kCFAllocatorDefault,
                "/System/Library/PrivateFrameworks/MediaRemote.framework" as CFString,
                .cfurlposixPathStyle,
                true),
              let bundle = CFBundleCreate(kCFAllocatorDefault, url),
              let pointer = CFBundleGetFunctionPointerForName(bundle, "MRMediaRemoteSendCommand" as CFString)
        else { return false }

        // MRMediaRemoteCommandTogglePlayPause == 2
        typealias SendCommandFn = @convention(c) (Int32, UnsafeMutableRawPointer?) -> UInt8
        let sendCommand = unsafeBitCast(pointer, to: SendCommandFn.self)
        return sendCommand(2, nil) != 0
    }

    private static func parseTimestamp(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)
    }

    private func run(_ executable: String, _ arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? data : nil
        } catch {
            return nil
        }
    }
}