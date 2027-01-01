import CoreGraphics
import Foundation
import SwiftUI
import WlcastFFI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

public enum ConnectionPhase: Equatable {
    case disconnected
    case connecting
    case connected(sessionId: UInt64?)
    case failed(String)
}

/// Main-actor observable store driving the SwiftUI views and bridging callbacks
/// from `WlcastClient` (`WlcastFFI.xcframework`) and `VideoToolboxDecoder`.
@MainActor
public final class WlcastSessionStore: ObservableObject {
    @Published public var serverAddress: String = "http://127.0.0.1:8080"
    @Published public var authToken: String = ""
    @Published public var phase: ConnectionPhase = .disconnected
    @Published public var windows: [UInt32: FfiWindowMeta] = [:]
    @Published public var windowFrames: [UInt32: CGImage] = [:]
    @Published public var selectedWindowId: UInt32?
    @Published public var remoteApps: [FfiAppEntry] = []
    @Published public var statusNote: String = ""

    private var client: WlcastClient?
    private let decoder = VideoToolboxDecoder()

    public init() {}

    public var sortedWindows: [FfiWindowMeta] {
        windows.values.sorted { $0.winId < $1.winId }
    }

    public func connect() {
        disconnect()
        let trimmedAddr = serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAddr.isEmpty else {
            phase = .failed("Enter a server address or wlcast-iroh: ticket")
            return
        }

        phase = .connecting
        statusNote = trimmedAddr.hasPrefix("wlcast-iroh:") || trimmedAddr.hasPrefix("iroh://")
            ? "Connecting over iroh QUIC…"
            : "Connecting over WebRTC…"

        let token = authToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = FfiConnectConfig(
            serverAddr: trimmedAddr,
            localIp: nil,
            authToken: token.isEmpty ? nil : token,
            tls: nil,
            videoOutput: .encodedAnnexB,
            audioOutput: .disabled
        )

        let bridge = EventBridge(store: self, decoder: decoder)
        do {
            let newClient = try WlcastClient.connect(config: config, handler: bridge)
            self.client = newClient
        } catch {
            self.phase = .failed(error.localizedDescription)
            self.statusNote = ""
        }
    }

    public func disconnect() {
        client?.disconnect()
        client = nil
        decoder.invalidate()
        phase = .disconnected
        windows.removeAll()
        windowFrames.removeAll()
        selectedWindowId = nil
        remoteApps.removeAll()
        statusNote = ""
    }

    public func launchApp(_ id: String) {
        client?.launchApp(id: id)
    }

    public func requestKeyframe() {
        client?.requestKeyframe()
    }

    public func closeWindow(_ winId: UInt32) {
        client?.sendWindowClose(winId: winId)
    }

    public func focusWindow(_ winId: UInt32) {
        selectedWindowId = winId
        client?.sendWindowFocus(winId: winId, focused: true)
    }

    public func sendPointerMove(winId: UInt32, x: Float, y: Float, reliable: Bool = false) {
        if reliable {
            client?.sendPointerMoveReliable(winId: winId, x: x, y: y)
        } else {
            client?.sendPointerMove(winId: winId, x: x, y: y)
        }
    }

    public func sendPointerClick(winId: UInt32, x: Float, y: Float, button: UInt32 = 272) {
        client?.sendWindowFocus(winId: winId, focused: true)
        client?.sendPointerMoveReliable(winId: winId, x: x, y: y)
        client?.sendPointerButton(winId: winId, button: button, pressed: true)
        client?.sendPointerButton(winId: winId, button: button, pressed: false)
    }

    public func sendScroll(winId: UInt32, dx: Float, dy: Float) {
        client?.sendPointerScroll(winId: winId, dx: dx, dy: dy)
    }

    // MARK: - Internal callbacks from EventBridge

    fileprivate func handleConnected() {
        phase = .connected(sessionId: nil)
        statusNote = "Connected"
        let display = Self.primaryDisplayInfo()
        client?.sendClientHello(displays: [display], resumeSessionId: nil)
        client?.requestAppList()
    }

    fileprivate func handleDisconnected() {
        decoder.invalidate()
        phase = .disconnected
        statusNote = "Disconnected"
    }

    fileprivate func handleEffect(_ effect: FfiSessionEffect) {
        switch effect {
        case let .serverHello(sessionId, _, _, _):
            phase = .connected(sessionId: sessionId)
        case let .windowCreated(window):
            windows[window.winId] = window
            if selectedWindowId == nil {
                selectedWindowId = window.winId
            }
        case let .windowUpdated(window):
            windows[window.winId] = window
        case let .windowRemoved(winId):
            windows.removeValue(forKey: winId)
            windowFrames.removeValue(forKey: winId)
            if selectedWindowId == winId {
                selectedWindowId = sortedWindows.first?.winId
            }
        case let .appList(apps):
            remoteApps = apps
        case let .clipboardText(text):
            Self.writeClipboard(text)
        case let .openUrl(urlString):
            Self.openExternalURL(urlString)
        default:
            break
        }
    }

    fileprivate func handleDecodedFrames(_ frames: [UInt32: CGImage]) {
        for (winId, image) in frames {
            windowFrames[winId] = image
        }
    }

    private static func primaryDisplayInfo() -> FfiDisplayInfo {
        #if os(macOS)
        if let screen = NSScreen.main {
            let scale = Float(screen.backingScaleFactor)
            let w = UInt16(clamping: Int(screen.frame.width))
            let h = UInt16(clamping: Int(screen.frame.height))
            return FfiDisplayInfo(w: w, h: h, scale: scale)
        }
        #elseif os(iOS)
        let screen = UIScreen.main
        let w = UInt16(clamping: Int(screen.bounds.width))
        let h = UInt16(clamping: Int(screen.bounds.height))
        return FfiDisplayInfo(w: w, h: h, scale: Float(screen.scale))
        #endif
        return FfiDisplayInfo(w: 1920, h: 1080, scale: 2.0)
    }

    private static func writeClipboard(_ text: String) {
        #if os(macOS)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = text
        #endif
    }

    private static func openExternalURL(_ urlString: String) {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            return
        }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #elseif os(iOS)
        UIApplication.shared.open(url)
        #endif
    }
}

private final class EventBridge: WlcastEventHandler, @unchecked Sendable {
    private weak var store: WlcastSessionStore?
    private let decoder: VideoToolboxDecoder

    init(store: WlcastSessionStore, decoder: VideoToolboxDecoder) {
        self.store = store
        self.decoder = decoder
    }

    func onConnected() {
        Task { @MainActor [weak store] in
            store?.handleConnected()
        }
    }

    func onDisconnected() {
        Task { @MainActor [weak store] in
            store?.handleDisconnected()
        }
    }

    func onEffect(effect: FfiSessionEffect) {
        Task { @MainActor [weak store] in
            store?.handleEffect(effect)
        }
    }

    func onEncodedVideo(epoch _: UInt32?, layout: FfiLayoutSnapshot?, annexb: Data) {
        decoder.decode(
            annexB: annexb,
            layout: layout,
            onWindows: { [weak store] frames in
                Task { @MainActor in
                    store?.handleDecodedFrames(frames)
                }
            },
            onNeedsKeyframe: { [weak store] in
                Task { @MainActor in
                    store?.requestKeyframe()
                }
            }
        )
    }

    func onDecodedFrame(epoch _: UInt32?, layout _: FfiLayoutSnapshot?, frame _: FfiDecodedFrame) {}

    func onAudioPcmu(pcmu _: Data) {}
}
