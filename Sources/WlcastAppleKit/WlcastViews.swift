import CoreGraphics
import SwiftUI
import WlcastFFI

public struct WlcastRootView: View {
    @ObservedObject private var store: WlcastSessionStore

    public init(store: WlcastSessionStore) {
        self.store = store
    }

    public var body: some View {
        NavigationSplitView {
            SidebarView(store: store)
        } detail: {
            DetailCanvasView(store: store)
        }
    }
}

private struct SidebarView: View {
    @ObservedObject var store: WlcastSessionStore

    var body: some View {
        List {
            Section("Connection") {
                TextField("http://host:8080 or wlcast-iroh:…", text: $store.serverAddress)
                    .textFieldStyle(.roundedBorder)
                SecureField("Auth token (optional)", text: $store.authToken)
                    .textFieldStyle(.roundedBorder)

                HStack {
                    switch store.phase {
                    case .connected:
                        Button("Disconnect", role: .destructive) {
                            store.disconnect()
                        }
                        Spacer()
                        Button("Keyframe") {
                            store.requestKeyframe()
                        }
                    case .connecting:
                        ProgressView()
                        Text("Connecting…")
                            .foregroundStyle(.secondary)
                    case .disconnected, .failed:
                        Button("Connect") {
                            store.connect()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                if case let .failed(msg) = store.phase {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if !store.statusNote.isEmpty {
                    Text(store.statusNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Remote Windows (\(store.windows.count))") {
                if store.sortedWindows.isEmpty {
                    Text("No mapped windows yet")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.sortedWindows, id: \.winId) { win in
                        HStack {
                            Button {
                                store.focusWindow(win.winId)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(win.title.isEmpty ? win.appId : win.title)
                                        .font(.body)
                                        .lineLimit(1)
                                    Text("#\(win.winId) · \(win.w)×\(win.h)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            Button {
                                store.closeWindow(win.winId)
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if !store.remoteApps.isEmpty {
                Section("Remote Apps") {
                    ForEach(store.remoteApps, id: \.id) { app in
                        Button(app.name) {
                            store.launchApp(app.id)
                        }
                    }
                }
            }
        }
        .navigationTitle("wlcast")
    }
}

private struct DetailCanvasView: View {
    @ObservedObject var store: WlcastSessionStore

    var body: some View {
        Group {
            if let winId = store.selectedWindowId, let meta = store.windows[winId] {
                RemoteWindowSurface(
                    meta: meta,
                    image: store.windowFrames[winId],
                    onTap: { x, y in
                        store.sendPointerClick(winId: winId, x: x, y: y)
                    },
                    onDrag: { x, y in
                        store.sendPointerMove(winId: winId, x: x, y: y)
                    }
                )
                .navigationTitle(meta.title.isEmpty ? meta.appId : meta.title)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "macwindow.on.rectangle")
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                    Text("Connect to a wlcast-server to stream Linux windows")
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
        }
    }
}

private struct RemoteWindowSurface: View {
    let meta: FfiWindowMeta
    let image: CGImage?
    let onTap: (Float, Float) -> Void
    let onDrag: (Float, Float) -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.92)
                if let image {
                    Image(decorative: image, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: geo.size.width, maxHeight: geo.size.height)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let pt = mapPoint(value.location, in: geo.size)
                                    onDrag(pt.x, pt.y)
                                }
                                .onEnded { value in
                                    let pt = mapPoint(value.location, in: geo.size)
                                    onTap(pt.x, pt.y)
                                }
                        )
                } else {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Waiting for VideoToolbox keyframe…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func mapPoint(_ point: CGPoint, in container: CGSize) -> (x: Float, y: Float) {
        let winW = max(CGFloat(meta.w), 1)
        let winH = max(CGFloat(meta.h), 1)
        let scale = min(container.width / winW, container.height / winH)
        let drawnW = winW * scale
        let drawnH = winH * scale
        let originX = (container.width - drawnW) * 0.5
        let originY = (container.height - drawnH) * 0.5
        let clampedX = min(max((point.x - originX) / max(scale, 0.001), 0), winW)
        let clampedY = min(max((point.y - originY) / max(scale, 0.001), 0), winH)
        return (Float(clampedX), Float(clampedY))
    }
}
