import AVFoundation
import Sash2GoCore
import SwiftUI
import VisionKit

struct ConnectView: View {
    @Environment(AppModel.self) private var app
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var scanning = false

    var body: some View {
        Form {
            if let door = app.door {
                Section {
                    if door.door.access == "login" {
                        TextField("Username or email", text: $username).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    SecureField("Password", text: $password).textContentType(.password)
                    Button("Sign in") { Task { await app.signIn(username: door.door.access == "login" ? username : nil, password: password); password = "" } }
                        .disabled(password.isEmpty)
                } header: { Text(door.door.organisation) } footer: {
                    Text(door.door.access == "login" ? "Use your Sashinator account." : "Use the password you were given for this scan.")
                }
                Button("Another address") { app.leaveDoor() }
            } else {
                Section {
                    if DataScannerViewController.isSupported {
                        Button("Scan the QR code", systemImage: "qrcode.viewfinder") {
                            Task {
                                if await AVCaptureDevice.requestAccess(for: .video) { scanning = true } else { app.problem = "Allow the camera for Sash2Go in the Settings app, or type the address." }
                            }
                        }
                    }
                    TextField("scan.example.com:411", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit { Task { await app.enter(address) } }
                    Button("Connect") { Task { await app.enter(address) } }.disabled(address.isEmpty)
                } footer: { Text("In Sashinator, open Wi-Fi Survey and then Phones. The code and the address are there.") }
            }
            if app.busy { ProgressView().frame(maxWidth: .infinity) }
        }
        .disabled(app.busy)
        .navigationTitle("Sash2Go")
        .sheet(isPresented: $scanning) {
            CodeScanner { text in
                scanning = false
                Task { await app.enter(text) }
            }
            .ignoresSafeArea()
        }
    }
}

private struct CodeScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private var found: ((String) -> Void)?
        init(_ found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items {
                guard let text = code.payloadStringValue else { continue }
                found?(text)
                found = nil
            }
        }
    }
}
