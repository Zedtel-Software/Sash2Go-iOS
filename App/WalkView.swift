import ARKit
import Sash2GoCore
import SwiftUI

/// Follows the phone over the plan and measures along the way.
@MainActor @Observable
final class WalkSession: Identifiable, Hashable {
    let floor: Floor
    let plan: Plan
    /// The saved scan it is measured on, or nil for the plan that the floor uses.
    private let scan: String?
    private(set) var alignment: Placement
    private(set) var points: [Point] = []
    private(set) var unsent: [Point] = []
    private(set) var me: Spot?
    private(set) var hint: String?
    private(set) var running = false
    private(set) var finished = false
    var problem: String?

    @ObservationIgnored private let server: Server
    @ObservationIgnored private let camera: ARSession
    @ObservationIgnored private let continues: Bool
    @ObservationIgnored private var hadScale: Bool
    @ObservationIgnored private var survey: Survey?
    @ObservationIgnored private var trail = Trail()
    @ObservationIgnored private var walked: Spot?
    @ObservationIgnored private var seen = 0.0
    /// What to do with the next tap, for as long as that matters.
    @ObservationIgnored private var advice = "Tap where you are on the plan."
    @ObservationIgnored private var adviceUntil = Date.distantPast
    @ObservationIgnored private var jobs: [Task<Void, Never>] = []

    /// With the `camera` of a scan the walk starts where the scan ended.
    init(server: Server, floor: Floor, scan: String? = nil, plan: Plan, alignment: Placement, hadScale: Bool, camera: ARSession? = nil) {
        self.server = server
        self.floor = floor
        self.plan = plan
        self.scan = scan
        self.alignment = alignment
        self.hadScale = hadScale
        self.camera = camera ?? ARSession()
        continues = camera != nil
    }

    nonisolated static func == (a: WalkSession, b: WalkSession) -> Bool { a === b }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    func start() {
        guard !running, !finished else { return }
        running = true
        if !continues { camera.run(ARWorldTrackingConfiguration()) }
        jobs = [
            Task { while !Task.isCancelled { follow(); try? await Task.sleep(for: .milliseconds(100)) } },
            Task { await measure() },
            Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(3)); await sendUnsent() } },
        ]
    }

    func stop() {
        jobs.forEach { $0.cancel() }
        jobs = []
        camera.pause()
        running = false
    }

    /// False when measurements are still on this phone.
    func finish() async -> Bool {
        stop()
        await sendUnsent()
        guard unsent.isEmpty else { return false }
        do {
            if let survey { try await server.finish(survey.id) }
            finished = true
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    func tapped(_ place: Spot) {
        guard let walked else { return }
        adviceUntil = Date.now.addingTimeInterval(4)
        switch alignment.here(walked: walked, plan: place) {
        case .first: advice = "Now walk at least 3 metres in a straight line, stop, and tap where you are."
        case .tooClose: advice = "That was too short. Walk a bit further, then tap where you are."
        case .doesNotFit: advice = "That does not fit the size of the plan. Tap exactly where you are."
        case .ready:
            adviceUntil = .distantPast
            trail.clear()
            if !hadScale, let scale = alignment.pixelsPerMetre {
                hadScale = true
                if scan == nil { Task { try? await server.setScale(floor.id, scale) } }
            }
        }
    }

    // ── Where ──

    private func follow() {
        guard let frame = camera.currentFrame, frame.timestamp > seen else { return }
        let pause = frame.timestamp - seen
        seen = frame.timestamp
        let at = frame.camera.transform.columns.3, now = Spot(Double(at.x), Double(at.z))
        switch frame.camera.trackingState {
        case .normal: break
        case .limited(.excessiveMotion): return lost("Slower, please.")
        case .limited(.insufficientFeatures): return lost("Point the camera at something with more detail or light.")
        case .limited(.relocalizing): return startOver()
        default: return lost("Move the phone around a little.")
        }
        // Nobody walks this fast: the camera counts from somewhere else now.
        if let walked, (now - walked).length > max(1, pause * 4) { return startOver() }
        walked = now
        me = alignment.toPlan(now)
        if let me { trail.add(at: Date.now.timeIntervalSinceReferenceDate, me) }
        hint = alignment.isReady && adviceUntil < .now ? nil : advice
    }

    private func lost(_ reason: String) {
        me = nil
        hint = reason
    }

    private func startOver() {
        walked = nil
        me = nil
        trail.clear()
        alignment.restart()
        advice = "The camera lost its place. Tap where you are on the plan."
        hint = advice
    }

    // ── What ──

    private func measure() async {
        var size = 250_000
        while !Task.isCancelled {
            guard me != nil else { try? await Task.sleep(for: .milliseconds(200)); continue }
            do {
                let start = Date.now, latency = try await server.latency(), test = try await server.download(size)
                // Big enough to mean something, small enough to be over within two steps.
                if test.seconds < 0.15 { size = min(size * 2, 8_000_000) } else if test.seconds > 0.8 { size = max(size / 2, 100_000) }
                let middle = start.addingTimeInterval(Date.now.timeIntervalSince(start) / 2)
                if let spot = trail.at(middle.timeIntervalSinceReferenceDate) {
                    let point = Point(spot, latency: round(latency * 10) / 10, download: round(test.mbps * 10) / 10, at: middle)
                    points.append(point)
                    unsent.append(point)
                }
                try await Task.sleep(for: .milliseconds(500))
            } catch is CancellationError { return } catch {
                if Task.isCancelled { return }
                if error is Refused { stop(); problem = error.localizedDescription; return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func sendUnsent() async {
        guard !unsent.isEmpty else { return }
        let batch = unsent
        do {
            if survey == nil { survey = try await server.startSurvey(floor: floor.id, scan: scan, name: "Sash2Go \(Date.now.formatted(date: .abbreviated, time: .shortened))") }
            guard let survey else { return }
            try await server.add(batch, to: survey.id)
            unsent.removeAll { batch.contains($0) }
        } catch let error as Refused {
            stop()
            problem = error.localizedDescription
        } catch {}
    }
}

struct WalkView: View {
    @Environment(\.dismiss) private var dismiss
    @State var session: WalkSession
    @State private var metric = Metric.download
    @State private var finishing = false
    @State private var leaving = false

    var body: some View {
        VStack(spacing: 12) {
            Text(session.hint ?? (session.finished ? "Saved in Sashinator" : "Walk around slowly")).font(.headline).multilineTextAlignment(.center).frame(minHeight: 44)
            PlanMap(plan: session.plan, points: session.points, metric: metric, scale: session.alignment.pixelsPerMetre, me: session.me, tap: session.running ? { session.tapped($0) } : nil)
            Picker("Show", selection: $metric) { ForEach(Metric.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            HStack {
                Text(session.points.last.map { metric.text(metric.value($0)) } ?? "Nothing measured yet")
                Spacer()
                Text("\(session.points.count) places" + (session.unsent.isEmpty ? "" : ", \(session.unsent.count) to send")).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            if session.finished {
                Button { dismiss() } label: { Text("Close").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
            } else {
                Button { finish() } label: { Text(finishing ? "Saving…" : session.running ? "Finish" : "Try to save again").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).disabled(finishing || session.points.isEmpty)
            }
            Text("Tap the plan where you are if the dot is off.").font(.footnote).foregroundStyle(.secondary)
        }
        .controlSize(.large)
        .padding()
        .navigationTitle(session.floor.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(!session.finished)
        .toolbar {
            if !session.finished { ToolbarItem(placement: .cancellationAction) { Button("Leave") { if session.unsent.isEmpty { dismiss() } else { leaving = true } } } }
        }
        .confirmationDialog("\(session.unsent.count) measurements are not in Sashinator yet. They will be lost.", isPresented: $leaving, titleVisibility: .visible) {
            Button("Leave anyway", role: .destructive) { dismiss() }
        }
        .alert("That did not work", isPresented: Binding(get: { session.problem != nil }, set: { if !$0 { session.problem = nil } })) {
            Button("OK") {}
        } message: { Text(session.problem ?? "") }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            session.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            session.stop()
        }
    }

    private func finish() {
        finishing = true
        Task {
            if !(await session.finish()), session.problem == nil { session.problem = "Some measurements could not be sent. Check the connection and try again." }
            finishing = false
        }
    }
}
