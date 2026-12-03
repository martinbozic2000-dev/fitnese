#if os(iOS) || os(watchOS)
import Foundation
import os
import WatchConnectivity

/// The WatchConnectivity session, for both sides. Phone → watch: `send(state:)` (application context, latest wins, plus
/// an immediate message when reachable). Watch → phone: `send(_:reachableOnly:)` (a message when reachable, with a
/// queued `transferUserInfo` fallback), and motion recordings as files (`send(motionFile:)`), which the phone moves into
/// `receivedFilesDirectory`. Payloads are decoded on WatchConnectivity's queue and handed to the main actor as Sendable
/// values.
@MainActor
public final class WatchConnectivityLink: NSObject, WatchCommandSending {
    public var onState: ((WatchState) -> Void)?
    public var onCommand: ((WatchCommand) -> Void)?
    public var onReachabilityChange: ((Bool) -> Void)?
    /// The session finished activating (sends before this are dropped: send the current state again).
    public var onActivated: (() -> Void)?
    /// A motion recording arrived (phone) and was stored at this URL.
    public var onMotionFile: ((URL) -> Void)?
    public private(set) var isReachable = false
    private let session: WCSession?
    /// Where received motion recordings are moved (phone); nil drops them.
    nonisolated let receivedFilesDirectory: URL?
    nonisolated static let log = Logger(subsystem: "com.rollins.gymrollins", category: "watch-link")
    nonisolated static let fileKindKey = "kind"
    nonisolated static let fileNameKey = "name"
    nonisolated static let motionKind = "motion"

    public init(receivedFilesDirectory: URL? = nil) {
        session = WCSession.isSupported() ? WCSession.default : nil
        self.receivedFilesDirectory = receivedFilesDirectory
        super.init()
    }

    /// Call once at launch, after setting the callbacks.
    public func activate() {
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    #if os(iOS)
    /// A paired Apple Watch has the GymRollins app.
    public var watchAppInstalled: Bool {
        guard let session, session.activationState == .activated else { return false }
        return session.isPaired && session.isWatchAppInstalled
    }
    #endif

    /// Phone → watch.
    public func send(state: WatchState) {
        guard let session, session.activationState == .activated else { return }
        #if os(iOS)
        guard session.isPaired, session.isWatchAppInstalled else { return }
        #endif
        do {
            let payload = try WatchEnvelope.encode(state)
            try session.updateApplicationContext(payload)
            if session.isReachable {
                session.sendMessage(payload, replyHandler: nil, errorHandler: Self.failureHandler("State", retry: nil))
            }
        } catch {
            Self.log.error("Sending state failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Watch → phone.
    @discardableResult
    public func send(_ command: WatchCommand, reachableOnly: Bool) -> Bool {
        guard let session, session.activationState == .activated,
              let payload = try? WatchEnvelope.encode(command) else { return false }
        if session.isReachable {
            // Not delivered: queue it instead, unless it only made sense right now.
            var retry: (@MainActor @Sendable () -> Void)?
            if !reachableOnly {
                retry = { [weak self] in
                    guard let self else { return }
                    self.queue(command)
                }
            }
            session.sendMessage(payload, replyHandler: nil, errorHandler: Self.failureHandler("Command", retry: retry))
            return true
        }
        guard !reachableOnly else { return false }
        queue(command)
        return true
    }

    /// Watch → phone: a finished motion recording, queued (delivered when the phone can take it, also after a relaunch).
    /// The file is deleted once it is delivered. False when the session isn't up yet or the file is already on its way.
    @discardableResult
    public func send(motionFile url: URL) -> Bool {
        guard let session, session.activationState == .activated else { return false }
        let name = url.lastPathComponent
        guard !session.outstandingFileTransfers.contains(where: { $0.file.fileURL.lastPathComponent == name }) else {
            return false
        }
        session.transferFile(url, metadata: [Self.fileKindKey: Self.motionKind, Self.fileNameKey: name])
        return true
    }

    /// A message's error handler. WatchConnectivity calls it on its own queue, and a closure written inside this
    /// class's main-actor methods is main-actor-isolated: Swift 6 stops the app when it runs anywhere else (the
    /// TestFlight crashes of builds 10 and 20, whenever a state message to the watch failed). So it is made here,
    /// outside the actor, and hops to the main actor for `retry`.
    nonisolated private static func failureHandler(
        _ what: String, retry: (@MainActor @Sendable () -> Void)?
    ) -> @Sendable (any Error) -> Void {
        { error in
            log.notice("\(what, privacy: .public) message failed: \(error.localizedDescription, privacy: .public)")
            guard let retry else { return }
            Task { @MainActor in retry() }
        }
    }

    private func queue(_ command: WatchCommand) {
        guard let session, let payload = try? WatchEnvelope.encode(command) else { return }
        session.transferUserInfo(payload)
    }

    fileprivate func deliver(_ decoded: WatchEnvelope.Decoded?) {
        switch decoded {
        case .state(let state): onState?(state)
        case .command(let command): onCommand?(command)
        case nil: break
        }
    }

    fileprivate func setReachable(_ reachable: Bool) {
        guard reachable != isReachable else { return }
        isReachable = reachable
        onReachabilityChange?(reachable)
    }

    nonisolated static func decode(_ payload: [String: Any]) -> WatchEnvelope.Decoded? {
        guard !payload.isEmpty else { return nil }
        do {
            return try WatchEnvelope.decode(payload)
        } catch {
            log.error("Ignored a watch payload: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}

extension WatchConnectivityLink: WCSessionDelegate {
    nonisolated public func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                                    error: Error?) {
        if let error { Self.log.error("Activation failed: \(error.localizedDescription, privacy: .public)") }
        let reachable = session.isReachable
        let context = Self.decode(session.receivedApplicationContext)
        Task { @MainActor in
            self.setReachable(reachable)
            self.deliver(context)
            self.onActivated?()
        }
    }

    nonisolated public func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in self.setReachable(reachable) }
    }

    nonisolated public func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let decoded = Self.decode(message)
        Task { @MainActor in self.deliver(decoded) }
    }

    nonisolated public func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let decoded = Self.decode(context)
        Task { @MainActor in self.deliver(decoded) }
    }

    nonisolated public func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let decoded = Self.decode(userInfo)
        Task { @MainActor in self.deliver(decoded) }
    }

    /// The file is only there until this returns, so it is moved here, on WatchConnectivity's queue.
    nonisolated public func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard let directory = receivedFilesDirectory,
              file.metadata?[Self.fileKindKey] as? String == Self.motionKind,
              let name = file.metadata?[Self.fileNameKey] as? String,
              MotionRecordingFormat.isFileName(name) else { return }
        let destination = directory.appendingPathComponent(name)
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.moveItem(at: file.fileURL, to: destination)
        } catch {
            Self.log.error("Storing a motion recording failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        Task { @MainActor in self.onMotionFile?(destination) }
    }

    /// Delivered: the watch's copy goes. A failed transfer keeps the file; it is sent again later.
    nonisolated public func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer,
                                    error: Error?) {
        if let error {
            Self.log.notice("Motion transfer failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        #if os(watchOS)
        try? FileManager.default.removeItem(at: fileTransfer.file.fileURL)
        #endif
    }

    #if os(iOS)
    nonisolated public func sessionDidBecomeInactive(_ session: WCSession) {}

    /// The user switched watches: activate again for the new one.
    nonisolated public func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated public func sessionWatchStateDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in self.setReachable(reachable) }
    }
    #endif
}
#endif
