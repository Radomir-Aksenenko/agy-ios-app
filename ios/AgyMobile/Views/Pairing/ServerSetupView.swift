import SwiftUI
import UIKit

struct ServerSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    var isModal: Bool = false

    @State private var name = "Antigravity PC"
    @State private var baseURL = ""
    @State private var token = ""
    @State private var isTesting = false
    @State private var errorMessage: String?
    @State private var showScanner = false

    var body: some View {
        NavigationStack {
            Form {
                if !isModal {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                Image(systemName: "bolt.horizontal.circle.fill")
                                    .font(.system(size: 38))
                                    .foregroundStyle(AgyTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("AgyMobile")
                                        .font(.title2.bold())
                                    Text("Native iOS client for Antigravity")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text("Run agy-bridge on your computer (with optional Cloudflare Tunnel or Tailscale), then scan the QR code from http://127.0.0.1:8787/pair.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section("Quick Pair") {
                    Button {
                        showScanner = true
                    } label: {
                        Label("Scan Pairing QR Code", systemImage: "qrcode.viewfinder")
                            .fontWeight(.semibold)
                    }

                    Button {
                        if let clip = UIPasteboard.general.string {
                            applyPairingString(clip)
                        }
                    } label: {
                        Label("Paste Pairing Link from Clipboard", systemImage: "doc.on.clipboard")
                    }
                }

                Section("Manual Configuration") {
                    TextField("Server Name", text: $name)
                    TextField("Bridge URL (https://... or http://192.168.x.x:8787)", text: $baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())
                    SecureField("Bearer Token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(AgyTheme.danger)
                    }
                }

                Section {
                    Button {
                        Task { await connect() }
                    } label: {
                        HStack {
                            Spacer()
                            if isTesting {
                                ProgressView().controlSize(.small)
                                Text("Connecting...")
                                    .padding(.leading, 6)
                            } else {
                                Text("Connect")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isTesting || baseURL.trimmingCharacters(in: .whitespaces).isEmpty || token.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle(isModal ? "Add Server" : "Connect to Bridge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isModal {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .sheet(isPresented: $showScanner) {
                QRScannerView { scanned in
                    applyPairingString(scanned)
                }
            }
        }
    }

    private func applyPairingString(_ raw: String) {
        if let payload = PairingPayload.parse(raw) {
            name = payload.name
            baseURL = payload.url
            token = payload.token
            errorMessage = nil
            Task { await connect() }
        } else {
            errorMessage = "Clipboard/QR is not a valid agybridge://pair link."
        }
    }

    private func connect() async {
        isTesting = true
        errorMessage = nil
        let ok = await appState.upsertServer(name: name, baseURL: baseURL, token: token)
        isTesting = false
        if ok {
            AgyTheme.hapticSuccess()
            if isModal { dismiss() }
        } else if case .failed(let msg) = appState.connectionState {
            errorMessage = msg
        } else {
            errorMessage = "Could not reach bridge server."
        }
    }
}
