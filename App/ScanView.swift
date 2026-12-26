import ARKit
import RoomPlan
import Sash2GoCore
import SwiftUI

/// Draws a floor plan with the LiDAR. The camera session goes on afterwards, so the walk knows where it is.
@MainActor @Observable
final class ScanModel: NSObject {
    enum Stage { case scanning, working, done(Drawing) }

    private(set) var stage = Stage.scanning
    private(set) var walls = 0
    var problem: String?
    @ObservationIgnored let camera = ARSession()
    @ObservationIgnored private(set) lazy var view: RoomCaptureView = {
        let view = RoomCaptureView(frame: .zero, arSession: camera)
        view.captureSession.delegate = self
        return view
    }()

    func start() {
        stage = .scanning
        walls = 0
        view.captureSession.run(configuration: RoomCaptureSession.Configuration())
    }

    func finish() {
        stage = .working
        view.captureSession.stop(pauseARSession: false)
    }

    func close() {
        view.captureSession.stop()
        camera.pause()
    }

    private func ended(_ data: CapturedRoomData, _ error: Error?) async {
        do {
            if let error { throw error }
            let room = try await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data)
            guard let drawing = Drawing(room.sides) else { throw Unavailable(text: "No walls were found. Walk along the walls and point the phone at them.") }
            // Without options the session keeps counting from the same place.
            camera.run(ARWorldTrackingConfiguration())
            stage = .done(drawing)
        } catch {
            problem = error.localizedDescription
            start()
        }
    }
}

extension ScanModel: RoomCaptureSessionDelegate {
    nonisolated func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        let count = room.walls.count
        Task { @MainActor in walls = count }
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: (any Error)?) {
        Task { @MainActor in
            // Leaving the page also ends the scan.
            if case .working = stage { await ended(data, error) } else if let error { problem = error.localizedDescription }
        }
    }
}

extension CapturedRoom {
    /// Seen from above. The camera's x goes right and its z goes down on the page.
    var sides: [Side] {
        func flat(_ surfaces: [Surface], _ kind: Side.Kind) -> [Side] {
            surfaces.map { surface in
                let m = surface.transform
                return Side(kind, middle: Spot(Double(m.columns.3.x), Double(m.columns.3.z)), along: Spot(Double(m.columns.0.x), Double(m.columns.0.z)), width: Double(surface.dimensions.x))
            }
        }
        return flat(walls, .wall) + flat(doors, .door) + flat(windows, .window) + flat(openings, .opening)
    }
}

private struct CaptureView: UIViewRepresentable {
    let model: ScanModel
    func makeUIView(context: Context) -> RoomCaptureView { model.view }
    func updateUIView(_ view: RoomCaptureView, context: Context) {}
}

struct ScanView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let server: Server
    let floor: Floor
    @State private var model = ScanModel()
    @State private var saving = false
    @State private var name = "Scan \(Date.now.formatted(date: .abbreviated, time: .shortened))"
    /// Saved already, if somebody comes back from the walk.
    @State private var saved: SavedScan?
    @State private var walk: WalkSession?

    var body: some View {
        Group {
            switch model.stage {
            case .scanning:
                CaptureView(model: model).ignoresSafeArea()
                    .overlay(alignment: .bottom) {
                        Button("Done") { model.finish() }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.walls == 0).padding()
                    }
            case .working:
                ProgressView("Drawing the plan…")
            case .done(let drawing):
                VStack(spacing: 16) {
                    PlanMap(plan: drawing.plan)
                    Text("\(metres(drawing.size.x)) × \(metres(drawing.size.y)) m").font(.headline)
                    TextField("Name", text: $name).textFieldStyle(.roundedBorder).disabled(saved != nil)
                    Button { save(drawing) } label: {
                        Text(saving ? "Saving…" : saved == nil ? "Save and measure" : "Measure again").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Scan again") { saved = nil; model.start() }
                    Text("Keep the app open and hold the phone upright. It is still following where you are.").font(.footnote).foregroundStyle(.secondary)
                }
                .disabled(saving)
                .controlSize(.large)
                .padding()
            }
        }
        .navigationTitle("Scan")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $walk) { WalkView(session: $0) }
        .alert("The scan stopped", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
        } message: { Text(model.problem ?? "") }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            if case .scanning = model.stage { model.start() }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = walk != nil
            if walk == nil { model.close() }
        }
    }

    private func metres(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

    private func save(_ drawing: Drawing) {
        saving = true
        Task {
            defer { saving = false }
            do {
                let scan = if let saved { saved } else { try await server.save(drawing, picture: drawing.png(), name: name, floor: floor.id) }
                saved = scan
                walk = WalkSession(server: server, floor: floor, scan: scan.id, plan: drawing.plan, alignment: Placement(drawing), hadScale: true, camera: model.camera)
            } catch let error as Refused where error.status == 404 || error.status == 405 {
                app.problem = "This Sashinator cannot save scans from this version of Sash2Go yet. Update it first."
            } catch { app.report(error) }
        }
    }
}
