import RoomPlan
import Sash2GoCore
import SwiftUI

struct FloorsView: View {
    @Environment(AppModel.self) private var app
    let server: Server
    @State private var sites: [Site]?

    var body: some View {
        List {
            ForEach(sites ?? []) { site in
                Section(site.name) {
                    if site.floors.isEmpty { Text("No floors yet. Add one in Sashinator.").foregroundStyle(.secondary) }
                    ForEach(site.floors) { floor in NavigationLink(floor.name) { FloorView(server: server, floor: floor) } }
                }
            }
            if sites?.isEmpty == true { Text("No sites yet. Add one in Sashinator.") }
            Section {
                Button("Disconnect", role: .destructive) { app.disconnect() }
            } footer: { Text("\(app.connection?.paired.organisation ?? "") · Sash2Go \(appVersion)") }
        }
        .overlay { if sites == nil { ProgressView() } }
        .navigationTitle("Floors")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        do { sites = try await server.sites() } catch { sites = sites ?? []; app.report(error) }
    }
}

/// The plan that somebody walks on.
struct Plan {
    var walls: [Wall]
    var picture: UIImage?
    var size: CGSize
}

struct FloorView: View {
    @Environment(AppModel.self) private var app
    let server: Server
    let floor: Floor
    /// A saved scan instead of the plan that the floor uses.
    var scan: SavedScan?
    @State private var scans: [SavedScan] = []
    @State private var plan: Plan?
    @State private var scale: Double?
    @State private var loaded = false
    @State private var scanning = false
    @State private var chosen: SavedScan?

    var body: some View {
        VStack(spacing: 16) {
            if let plan {
                PlanMap(plan: plan)
                NavigationLink {
                    WalkView(session: WalkSession(server: server, floor: floor, scan: scan?.id, plan: plan, alignment: Placement(scale: scale), hadScale: scale != nil))
                } label: { Label("Measure on this plan", systemImage: "figure.walk").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            } else if loaded {
                ContentUnavailableView("No plan yet", systemImage: "map", description: Text(RoomCaptureSession.isSupported ? "Scan the floor to make one." : "This phone has no LiDAR. Add a plan in Sashinator."))
            } else {
                Spacer()
                ProgressView()
                Spacer()
            }
            if !scans.isEmpty {
                Menu("Saved scans (\(scans.count))") { ForEach(scans) { saved in Button(saved.name) { chosen = saved } } }
            }
            if RoomCaptureSession.isSupported && loaded && scan == nil {
                Button { scanning = true } label: { Label("Scan with LiDAR", systemImage: "camera.metering.matrix").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
        }
        .controlSize(.large)
        .padding()
        .navigationTitle(scan?.name ?? floor.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $scanning) { ScanView(server: server, floor: floor) }
        .navigationDestination(item: $chosen) { FloorView(server: server, floor: floor, scan: $0) }
        .task { await load() }
    }

    private func load() async {
        do {
            let detail = if let scan { try await server.scan(scan.id) } else { try await server.floor(floor.id) }
            let picture = detail.hasPlan ? UIImage(data: try await server.picture(floor: floor.id, scan: scan?.id)) : nil
            scans = detail.scans ?? []
            scale = detail.scale
            // Places on a plan are the pixels of its picture. Sashinator uses 1200 × 800 for floors without one.
            let size = picture.map { CGSize(width: $0.size.width * $0.scale, height: $0.size.height * $0.scale) } ?? CGSize(width: 1200, height: 800)
            plan = picture == nil && detail.walls.isEmpty ? nil : Plan(walls: detail.walls, picture: picture, size: size)
        } catch { app.report(error) }
        loaded = true
    }
}
